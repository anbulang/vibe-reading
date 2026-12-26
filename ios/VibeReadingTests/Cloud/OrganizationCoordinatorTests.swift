import XCTest
import PencilKit
@testable import VibeReading

@MainActor
final class OrganizationCoordinatorTests: CloudPDFTestCase {
    private final class Transport {
        var requests: [URLRequest] = []
        var duringRequest: (() async throws -> Void)?

        @MainActor func send(_ request: URLRequest) async throws -> (Data, Int) {
            requests.append(request)
            try await duringRequest?()
            let content = #"{"items":[{"kind":"summary","title":"温度","summary":"记录温度的变化。","sources":[1]}]}"#
            let message = ["role": "assistant", "content": content]
            return (try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": "stop", "message": message]]
            ]), 200)
        }
    }

    @MainActor
    private final class Reader {
        var book: Book
        var cards = ChapterCards() {
            didSet { afterEdit?() }
        }
        var afterEdit: (() -> Void)?
        var onRead: (() -> Void)?
        var readOnly = false
        let mark: UUID
        let root: URL
        var library: BookLibrary
        let store: ReaderStore
        let transport = Transport()
        let settings: CloudSettings
        var recognize: OrganizationCoordinator.Recognize = { _ in nil }
        lazy var coordinator = makeCoordinator()

        init(book: Book, selection: TextAnchor, library: BookLibrary, root: URL) throws {
            self.root = root
            self.book = book
            self.library = library
            store = ReaderStore(root: root)
            mark = cards.upsert(selection, action: .mark(.yellow))
            settings = CloudSettings(transport: transport.send)
            try settings.save(root: "https://example.invalid", model: "one", key: "synthetic-A")
        }

        func makeCoordinator() -> OrganizationCoordinator {
            OrganizationCoordinator(library: library, store: store, settings: settings, recognize: recognize) { [weak self] in
                guard let self else { return nil }
                onRead?()
                return .init(book: book, cards: cards, readOnly: readOnly)
            }
        }

        var first: Chapter { book.chapters[0] }
        func organize(manual: Bool = false) async {
            await coordinator.organize(first, manual: manual)?.value
        }

        func disk(_ chapter: Chapter) async throws -> OrganizationArchive.Record? {
            try await library.organizationArchive(for: book.id).record(for: chapter.pages)
        }
    }

    private func reader(authorized: Bool = true) async throws -> Reader {
        let pdf = try makeBook(lines: [
            "1.1 Temperature\nMeasure the current temperature.\nKeep the final line here.",
            "Second page.\nReserve these words.", "Next chapter.\nKeep the end."
        ])
        let root = folder.appending(path: UUID().uuidString)
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: pdf.url)
        var draft = ChapterDraft(book: book)
        try draft.apply(.update(title: "Measuring", firstPage: 1), at: 0)
        try draft.apply(.split(title: "Next", firstPage: 3), at: 0)
        let updated = try await library.saveChapters(draft, for: book)
        let reader = try Reader(book: updated, selection: text("Measure", in: updated), library: library, root: root)
        if authorized { try reader.settings.enableOrganization() }
        return reader
    }

    func testRevisitAndRestartIssueOnlyOneAutomaticRequest() async throws {
        let r = try await reader()
        r.transport.duringRequest = { [unowned r] in
            let saved = try await r.disk(r.first)
            guard case .running = saved?.status else { return XCTFail("发送前必须先保存任务和本机版") }
            XCTAssertEqual(saved?.processed.count, 1)
            XCTAssertEqual(saved?.latest.materials.sections.flatMap(\.cards).map(\.id), [r.mark])
            XCTAssertNotNil(r.coordinator.archive?.record(for: r.first.pages))
            XCTAssertEqual(r.coordinator.status(for: r.first), .running)
            r.cards.update(r.mark) {
                $0.conversation.draft = "UNSENT"
                $0.mark(.green)
            }
        }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        await r.organize()
        r.library = BookLibrary(root: r.root)
        r.coordinator = r.makeCoordinator()
        try await r.coordinator.reload()
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        await r.organize()
        let requestCount = r.transport.requests.count
        XCTAssertEqual(requestCount, 1)
        let saved = try await r.disk(r.first)
        XCTAssertEqual(saved?.latest.items.first?.cardIDs, [r.mark])
    }

    func testChatOnlyThenEnableAndChangeServiceDoesNotBackfill() async throws {
        let r = try await reader(authorized: false)
        try r.settings.enable()
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .local)
        try r.settings.enableOrganization()
        await r.organize()
        try r.settings.save(root: "https://other.invalid", model: "two", key: "synthetic-B")
        try r.settings.enableOrganization()
        await r.organize()
        XCTAssertTrue(r.transport.requests.isEmpty)
        await r.organize(manual: true)
        XCTAssertEqual(r.transport.requests.map(\.url?.host), ["other.invalid"])
    }

    func testCardEditStalesResultAndOfflineRevisitKeepsOldResultUntilManualRetry() async throws {
        let r = try await reader()
        await r.organize()
        r.cards.update(r.mark) { $0.note = "REVISED" }
        XCTAssertEqual(r.coordinator.status(for: r.first), .needsUpdate)
        r.transport.duringRequest = { throw CloudError.offline }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .failed)
        r.transport.duringRequest = nil
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 2)
        let failed = try await r.disk(r.first)
        XCTAssertEqual(failed?.previous?.items.first?.cardIDs, [r.mark])
        XCTAssertEqual(failed?.status, .retry)
        await r.organize(manual: true)
        XCTAssertEqual(r.transport.requests.count, 3)
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        let body = try XCTUnwrap(r.transport.requests.last?.httpBody)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("REVISED"))
    }

    func testEditedCardCannotReceiveLateReplyOrBeReplacedByStalePreview() async throws {
        let r = try await reader()
        r.transport.duringRequest = { [unowned r] in
            r.cards.update(r.mark) { $0.note = "EDIT" }
        }
        await r.organize()
        let saved = try await r.disk(r.first)
        XCTAssertEqual(saved?.status, .retry)
        XCTAssertEqual(saved?.latest.items, [])
        XCTAssertEqual(r.coordinator.status(for: r.first), .needsUpdate)
    }

    func testSplitInvalidatesTaskAndMarksBothNewRangesForUpdate() async throws {
        let r = try await reader()
        let original = r.first
        r.transport.duringRequest = { [unowned r] in
            var draft = ChapterDraft(book: r.book)
            try draft.apply(.split(title: "New section", firstPage: 2), at: 0)
            r.book = try await r.library.saveChapters(draft, for: r.book)
        }
        await r.organize()
        let saved = try await r.disk(original)
        XCTAssertEqual(saved?.status, .retry)
        XCTAssertEqual(saved?.latest.items, [])
        XCTAssertEqual(r.coordinator.status(for: r.first), .needsUpdate)
        XCTAssertEqual(r.coordinator.status(for: r.book.chapters[1]), .needsUpdate)
        XCTAssertNil(r.coordinator.organize(original, manual: true))
    }

    func testRevokeAndEnableCannotFinishOrResend() async throws {
        let r = try await reader()
        r.transport.duringRequest = { [unowned r] in
            try r.settings.disableOrganization()
            try r.settings.enableOrganization()
        }
        await r.organize()
        let saved = try await r.disk(r.first)
        XCTAssertEqual(saved?.status, .retry)
        XCTAssertEqual(saved?.latest.items, [])
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
    }

    func testRevokedCloudRetryWaitsForAuthorizationAndManualSendEvenAfterReopening() async throws {
        let r = try await reader()
        r.transport.duringRequest = { throw CloudError.offline }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .failed)
        try r.settings.disableOrganization()
        XCTAssertEqual(r.coordinator.status(for: r.first), .authorizationRequired, "不能提示同版仅本机重试")
        XCTAssertNil(r.coordinator.organize(r.first, manual: true))
        r.library = BookLibrary(root: r.root)
        r.coordinator = r.makeCoordinator()
        try await r.coordinator.reload()
        XCTAssertEqual(r.coordinator.status(for: r.first), .authorizationRequired)
        let disk = try await r.disk(r.first)
        XCTAssertEqual(disk?.status, .retry)
        XCTAssertEqual(disk?.latest.materials.sections.flatMap(\.cards).map(\.id), [r.mark])
        try r.settings.enableOrganization()
        XCTAssertEqual(r.coordinator.status(for: r.first), .failed)
        r.transport.duringRequest = nil
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
        await r.organize(manual: true)
        XCTAssertEqual(r.transport.requests.count, 2)
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
    }

    func testRevocationDoesNotBlockLocalUpdateOrRetryOfLocalSaveFailure() async throws {
        let r = try await reader()
        r.transport.duringRequest = { throw CloudError.offline }
        await r.organize()
        try r.settings.disableOrganization()
        r.cards.update(r.mark) { $0.note = "本机修改" }
        XCTAssertEqual(r.coordinator.status(for: r.first), .needsUpdate)
        await r.organize(manual: true)
        XCTAssertEqual(r.coordinator.status(for: r.first), .local)
        XCTAssertEqual(r.transport.requests.count, 1)

        let local = try await reader(authorized: false)
        local.library = BookLibrary(root: local.root, writeOrganization: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        local.coordinator = local.makeCoordinator()
        await local.organize()
        XCTAssertEqual(local.coordinator.status(for: local.first), .failed)
        let retry = try XCTUnwrap(local.coordinator.organize(local.first, manual: true))
        await retry.value
        XCTAssertEqual(local.coordinator.status(for: local.first), .failed)
        XCTAssertTrue(local.transport.requests.isEmpty)
    }

    func testReadOnlyAndFailedPersistencePreventTransmission() async throws {
        let r = try await reader()
        r.readOnly = true
        await r.organize(manual: true)
        let absent = try await r.disk(r.first)
        XCTAssertNil(absent)
        r.readOnly = false
        r.library = BookLibrary(root: r.root, writeOrganization: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        r.coordinator = r.makeCoordinator()
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .failed)
        XCTAssertTrue(r.transport.requests.isEmpty)
    }

    func testSwitchBookLeavesRetryAndNoBackfill() async throws {
        let r = try await reader()
        let first = r.book
        let second = try makeBook(lines: ["Other book."])
        r.transport.duringRequest = { [unowned r] in
            r.book = try await r.library.importPDF(from: second.url)
            r.coordinator.reset()
        }
        await r.organize()
        XCTAssertNil(r.coordinator.archive)
        r.book = try await r.library.open(id: first.id)
        let saved = try await r.disk(r.first)
        XCTAssertEqual(saved?.status, .retry)
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
    }

    func testDeletionDuringRequestDoesNotRecreateFolder() async throws {
        let r = try await reader()
        r.transport.duringRequest = { [unowned r] in
            let shelf = try await r.library.shelf()
            _ = try await r.library.delete([XCTUnwrap(shelf.first)])
        }
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.book.url.deletingLastPathComponent().path))
    }
}

extension OrganizationCoordinatorTests {
    private func drawing(_ rows: [CGFloat]) -> PKDrawing {
        PKDrawing(strokes: rows.map { y in
            let points = [40, 60, 80].map { x in
                PKStrokePoint(location: CGPoint(x: CGFloat(x), y: y), timeOffset: Double(x) / 100,
                              size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
            }
            let path = PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 12345))
            return PKStroke(ink: PKInk(.pen, color: .blue), path: path, randomSeed: UInt32(y))
        })
    }

    private func addInk(_ r: Reader) async throws -> InkAttachment {
        let page = PageKey(bookID: r.book.id, index: 0)
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 700, height: 800),
                                    rotation: 0)
        let original = drawing([50, 200])
        let ink = InkPage(revision: 1, geometry: geometry, drawingData: original.dataRepresentation())
        let saved = try await r.store.saveInk(ink, for: page)
        XCTAssertTrue(saved)
        let copy = try InkAttachment.copy(from: original, indices: IndexSet(integer: 0), page: page, geometry: geometry)
        r.cards.update(r.mark) { $0.attachments = [copy] }
        return copy
    }

    func testSamePageCandidateTextAndStrokesNeverReachTransportOrChangeVersion() async throws {
        let r = try await reader()
        let copy = try await addInk(r)
        r.recognize = { copy in
            let strokes = try PKDrawing(data: copy.drawingData).strokes
            return strokes.count == 1 && strokes.first?.randomSeed == 50 ? "COLLECTED" : "CANDIDATE"
        }
        let suggestions = try await r.coordinator.inkSuggestions(for: r.first)
        XCTAssertEqual(suggestions.map(\.copy.recognizedText), ["CANDIDATE"])
        await r.organize()
        XCTAssertEqual(r.coordinator.recognizedText(for: copy), "COLLECTED")
        XCTAssertNil(r.cards[r.mark]?.attachments.first?.recognizedText)
        let request = try XCTUnwrap(r.transport.requests.first?.httpBody)
        let body = String(decoding: request, as: UTF8.self)
        XCTAssertTrue(body.contains("COLLECTED"))
        XCTAssertFalse(body.contains("CANDIDATE"))
        let changed = InkPage(revision: 2, geometry: copy.geometry, drawingData: drawing([50, 220]).dataRepresentation())
        _ = try await r.store.saveInk(changed, for: copy.page)
        r.recognize = { _ in "DIFFERENT" }
        r.coordinator = r.makeCoordinator()
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
        let data = try Data(contentsOf: r.book.url.deletingLastPathComponent().appending(path: "organization.json"))
        let local = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(local.contains("COLLECTED"))
        XCTAssertFalse(local.contains("CANDIDATE"))
    }

    func testOCRFailureLeavesMarkAndReportsPartialCoverage() async throws {
        let r = try await reader()
        _ = try await addInk(r)
        r.recognize = { _ in throw CocoaError(.fileReadUnknown) }
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
        XCTAssertEqual(r.coordinator.status(for: r.first), .partial)
    }

    func testCardRemovedWhilePreparingCannotBeSent() async throws {
        let r = try await reader()
        _ = try await addInk(r)
        r.recognize = { [unowned r] copy in
            guard try PKDrawing(data: copy.drawingData).strokes.first?.randomSeed == 50 else { return nil }
            await MainActor.run { r.cards.remove(r.mark) }
            return "REMOVED"
        }
        await r.organize()
        XCTAssertTrue(r.transport.requests.isEmpty)
    }

    func testReopenFindsChangedFirstChapterAndKeepsPerChapterDeduplication() async throws {
        let r = try await reader()
        let second = r.book.chapters[1]
        await r.organize()
        await r.coordinator.organize(second, manual: false)?.value
        XCTAssertEqual(r.coordinator.latestChapter, second)
        r.cards.update(r.mark) { $0.note = "回到第一章" }
        r.transport.duringRequest = { throw CloudError.offline }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .failed)
        XCTAssertEqual(r.transport.requests.count, 2)

        r.library = BookLibrary(root: r.root)
        r.coordinator = r.makeCoordinator()
        try await r.coordinator.reload()
        XCTAssertEqual(r.coordinator.latestChapter, r.first)
        XCTAssertEqual(r.coordinator.status(for: r.first), .failed)
        XCTAssertEqual(r.coordinator.status(for: second), .local)
        await r.coordinator.organize(second, manual: false)?.value
        XCTAssertEqual(r.coordinator.latestChapter, r.first, "重复到达不改变最近实际处理章")
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 2)
        XCTAssertEqual(r.coordinator.archive?.record(for: r.first.pages)?.processed.count, 2)
        XCTAssertEqual(r.coordinator.archive?.record(for: second.pages)?.processed.count, 1)
    }

    func testSlowerLocalPreparationDoesNotOvertakeLaterChapterAfterRestart() async throws {
        let r = try await reader(authorized: false)
        let second = r.book.chapters[1]
        _ = try await addInk(r)
        r.recognize = { [unowned r] copy in
            guard try PKDrawing(data: copy.drawingData).strokes.first?.randomSeed == 50 else { return nil }
            await r.coordinator.organize(second, manual: false)?.value
            return "收录手写"
        }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .local)
        XCTAssertEqual(r.coordinator.latestChapter, second)
        r.library = BookLibrary(root: r.root)
        r.coordinator = r.makeCoordinator()
        try await r.coordinator.reload()
        XCTAssertEqual(r.coordinator.latestChapter, second)
        XCTAssertTrue(r.transport.requests.isEmpty)
    }

    func testLateFirstChapterResponseDoesNotMovePromptBackAfterRestart() async throws {
        let r = try await reader()
        let second = r.book.chapters[1]
        r.transport.duringRequest = { [unowned r] in
            await r.coordinator.organize(second, manual: false)?.value
        }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        XCTAssertEqual(r.coordinator.latestChapter, second)
        r.library = BookLibrary(root: r.root)
        r.coordinator = r.makeCoordinator()
        try await r.coordinator.reload()
        XCTAssertEqual(r.coordinator.latestChapter, second)
        XCTAssertEqual(r.transport.requests.count, 1)
    }

    func testProcessingAnotherChapterDoesNotLoseFirstOrManualEdits() async throws {
        let r = try await reader()
        let second = r.book.chapters[1]
        r.transport.duringRequest = { [unowned r] in
            var archive = try await r.library.organizationArchive(for: r.book.id)
            let materials = try XCTUnwrap(archive.record(for: r.first.pages)?.latest.materials)
            archive.adjust(.init(title: "我的标题", expanded: true), section: materials.sections[0], in: materials)
            try await r.library.saveOrganization(archive, for: r.book)
            await r.coordinator.organize(second, manual: false)?.value
        }
        await r.organize()
        let archive = try await r.library.organizationArchive(for: r.book.id)
        let materials = try XCTUnwrap(archive.record(for: r.first.pages)?.latest.materials)
        XCTAssertEqual(archive.adjustment(for: materials.sections[0], in: materials)?.title, "我的标题")
        XCTAssertEqual(r.coordinator.latestChapter, second)
        XCTAssertEqual(r.coordinator.status(for: second), .local)
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
    }
}

extension OrganizationCoordinatorTests {
    func testOnlyUserScrollingCanReachEndAndFastScrollDoesNotUploadSkippedChapters() async throws {
        let r = try await reader()
        var arrival = ChapterArrival()
        func move(_ page: Int, bottom: Bool = false, scrolling: Bool = true) -> Chapter? {
            arrival.observe(book: r.book, page: page, bottomVisible: bottom, scrolling: scrolling)
        }
        XCTAssertNil(move(1, scrolling: false), "恢复页码")
        XCTAssertNil(move(0, scrolling: false))
        XCTAssertNil(move(1, scrolling: false), "内部定位")
        XCTAssertNil(move(1))
        XCTAssertEqual(move(2), r.first, "恢复或原文定位后继续滚动仍能读完这一章")
        XCTAssertNil(move(0, scrolling: false))
        XCTAssertNil(move(1))
        XCTAssertEqual(move(1, bottom: true), r.first)
        XCTAssertNil(move(1, bottom: true))
        XCTAssertNil(move(1, bottom: true, scrolling: false))
        XCTAssertEqual(move(2), r.first, "末页可能又有新标记")
        XCTAssertNil(move(2, scrolling: false))
        XCTAssertEqual(move(2, bottom: true), r.book.chapters[1])
        XCTAssertNil(move(2, bottom: true))
        XCTAssertNil(move(0, scrolling: false))
        XCTAssertEqual(move(2), r.first)
        XCTAssertNil(move(0, scrolling: false))
        r.book.chapterRevision = UUID()
        XCTAssertNil(move(1), "分章后须重新定位")
    }

    func testEditedSupplementSettingDoesNotEnqueueOrResendOriginalVersion() async throws {
        let r = try await reader()
        await r.organize()
        try r.settings.setSupplementsEnabled(false)
        XCTAssertEqual(r.coordinator.status(for: r.first), .needsUpdate)
        XCTAssertEqual(r.transport.requests.count, 1)
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 2)
        try r.settings.setSupplementsEnabled(true)
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 2)
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
    }

    func testPlaceholderAndDraftAloneDoNotMakeNewMaterials() async throws {
        let r = try await reader()
        await r.organize()
        r.cards.update(r.mark) {
            $0.conversation.append(.assistant, text: CloudAnswer.insufficient.text, quote: nil)
            $0.conversation.failed = true
        }
        let draft = ReadingCard(id: UUID(), source: .text(try text("Second", in: r.book, page: 1)),
                                chat: CardConversation(draft: "UNSENT"))
        r.cards.insert(draft)
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
    }
}

extension OrganizationCoordinatorTests {
    func testMarkAddedAtBottomIsIncludedWhenCrossingBoundaryAndRepeatedCallbacksDoNotResend() async throws {
        let r = try await reader()
        var arrival = ChapterArrival()
        func move(_ page: Int, _ bottom: Bool, scrolling: Bool = true) async {
            if let chapter = arrival.observe(book: r.book, page: page, bottomVisible: bottom, scrolling: scrolling) {
                await r.coordinator.organize(chapter, manual: false)?.value
            }
        }
        await move(0, true, scrolling: false)
        await move(1, false)
        XCTAssertTrue(r.transport.requests.isEmpty)
        await move(1, true)
        XCTAssertEqual(r.transport.requests.count, 1)
        await move(1, true, scrolling: false)
        _ = r.cards.upsert(try text("Second", in: r.book, page: 1), action: .mark(.pink))
        await move(1, true)
        XCTAssertEqual(r.transport.requests.count, 1)
        await move(2, false)
        await move(2, false)
        XCTAssertEqual(r.transport.requests.count, 2)
        let body = try XCTUnwrap(r.transport.requests.last?.httpBody)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("Second"))
    }
}

private extension BookLibrary {
    func occupyQueue(until released: DispatchSemaphore, entered: CheckedContinuation<Void, Never>) {
        entered.resume()
        if released.wait(timeout: .now() + 3) != .success { XCTFail("未及时释放书库队列") }
    }
}

extension OrganizationCoordinatorTests {
    func testEditRevocationOrSupplementChangeWhileCommitIsQueuedCannotPublishLateAnswer() async throws {
        enum Change: CaseIterable { case note, revoke, supplements }
        for change in Change.allCases {
            let r = try await reader()
            await r.organize()
            let previous = try await r.disk(r.first)
            XCTAssertEqual(previous?.latest.items.count, 1)
            r.afterEdit = { [unowned r] in r.coordinator.sourceDidChange() }
            let released = DispatchSemaphore(value: 0)
            r.transport.duringRequest = { [unowned r] in
                // 让传输正常返回，先占住书库队列，再等主线程核对最后一份快照并排队回写。
                await withCheckedContinuation { entered in
                    Task.detached { [library = r.library] in
                        await library.occupyQueue(until: released, entered: entered)
                    }
                }
                r.onRead = { [unowned r] in
                    r.onRead = nil
                    Task { @MainActor in
                        defer { released.signal() }
                        do {
                            switch change {
                            case .note: r.cards.update(r.mark) { $0.note = "NEW" }
                            case .revoke: try r.settings.disableOrganization()
                            case .supplements: try r.settings.setSupplementsEnabled(false)
                            }
                        } catch { XCTFail("修改章末设置失败") }
                    }
                }
            }
            await r.organize(manual: true)
            let saved = try await r.disk(r.first)
            XCTAssertEqual(saved?.status, .retry, "\(change)")
            XCTAssertEqual(saved?.latest.items, previous?.latest.items, "\(change)")
            XCTAssertEqual(r.transport.requests.count, 2)
        }
    }

    func testResetClosesInterruptedAttemptEvenBeforeTransportReturns() async throws {
        let r = try await reader()
        r.transport.duringRequest = { [unowned r] in
            r.coordinator.reset()
            let monitor = Task {
                let deadline = ContinuousClock.now.advanced(by: .seconds(1))
                while .now < deadline {
                    if try await r.disk(r.first)?.status == .retry { return true }
                    try await Task.sleep(for: .milliseconds(10))
                }
                return false
            }
            let closed = try? await monitor.value
            XCTAssertEqual(closed, true)
        }
        await r.organize()
    }
}

extension OrganizationCoordinatorTests {
    func testPDFReplacedDuringRequestInvalidatesResponseEvenWhenContentsMatch() async throws {
        let r = try await reader()
        r.transport.duringRequest = { [unowned r] in
            let original = try Data(contentsOf: r.book.url)
            try original.write(to: r.book.url, options: .atomic)
        }
        await r.organize()
        let saved = try await r.disk(r.first)
        XCTAssertEqual(saved?.status, .retry)
        XCTAssertEqual(saved?.latest.items, [])
        await r.organize()
        XCTAssertEqual(r.transport.requests.count, 1)
    }

    func testAuthorizationCapturedAtArrivalAndSameChapterTaskCoalesces() async throws {
        let r = try await reader(authorized: false)
        let first = try XCTUnwrap(r.coordinator.organize(r.first, manual: false))
        try r.settings.enableOrganization()
        let second = try XCTUnwrap(r.coordinator.organize(r.first, manual: false))
        await first.value
        await second.value
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .local)
        XCTAssertTrue(r.transport.requests.isEmpty)
    }
}

extension OrganizationCoordinatorTests {
    func testSingleFlingThroughConsecutiveChapterCallbacksOnlySendsDepartureChapter() async throws {
        let r = try await reader()
        var draft = ChapterDraft(book: r.book)
        try draft.apply(.split(title: "Middle", firstPage: 2), at: 0)
        r.book = try await r.library.saveChapters(draft, for: r.book)
        _ = r.cards.upsert(try text("Second", in: r.book, page: 1), action: .mark(.green))
        var arrival = ChapterArrival()
        func move(_ page: Int, _ scrolling: Bool, _ bottom: Bool = false) async {
            if let chapter = arrival.observe(book: r.book, page: page, bottomVisible: bottom, scrolling: scrolling) {
                await r.coordinator.organize(chapter, manual: false)?.value
            }
        }
        await move(0, false)
        await move(0, true, true)
        await move(1, true)
        await move(1, true, true)
        await move(2, true)
        await move(2, false)
        XCTAssertEqual(r.transport.requests.count, 1)
        XCTAssertEqual(r.coordinator.archive?.records.count, 1)
        XCTAssertEqual(r.coordinator.latestChapter, r.first)
        // 再次停在中间章后新起一次滚动，这才是真实的第二次到达。
        await move(1, false)
        await move(2, true)
        XCTAssertEqual(r.transport.requests.count, 2)
        XCTAssertEqual(r.coordinator.latestChapter, r.book.chapters[1])
    }
}

extension OrganizationCoordinatorTests {
    func testManualRetryDuringAutomaticDedupResendsExactlyOnce() async throws {
        let r = try await reader()
        r.transport.duringRequest = { throw CloudError.offline }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .failed)
        r.transport.duringRequest = nil
        let revisit = try XCTUnwrap(r.coordinator.organize(r.first, manual: false))
        let retry = try XCTUnwrap(r.coordinator.organize(r.first, manual: true))
        await revisit.value
        await retry.value
        let saved = try await r.disk(r.first)
        XCTAssertEqual(saved?.status, .ready)
        XCTAssertEqual(r.transport.requests.count, 2)
    }

    func testManualRetryMustStillMatchSourceAndAuthorizationWhenDispatched() async throws {
        enum Change: CaseIterable { case revoke, note, authorizedAfterManual }
        for change in Change.allCases {
            let r = try await reader()
            r.transport.duringRequest = { throw CloudError.offline }
            await r.organize()
            r.transport.duringRequest = nil
            let revisit = try XCTUnwrap(r.coordinator.organize(r.first, manual: false))
            if change == .authorizedAfterManual { try r.settings.disableOrganization() }
            let retry = try XCTUnwrap(r.coordinator.organize(r.first, manual: true))
            switch change {
            case .revoke:
                try r.settings.disableOrganization()
                try r.settings.enableOrganization()
            case .note: r.cards.update(r.mark) { $0.note = "NEW" }
            case .authorizedAfterManual: try r.settings.enableOrganization()
            }
            await revisit.value
            await retry.value
            XCTAssertEqual(r.transport.requests.count, 1, "\(change)")
        }
    }

    func testManualRequestMergesWithAnAutomaticRequestAlreadyInTransport() async throws {
        let r = try await reader()
        r.transport.duringRequest = { [unowned r] in
            r.transport.duringRequest = nil
            _ = r.coordinator.organize(r.first, manual: true)
        }
        await r.organize()
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        XCTAssertEqual(r.transport.requests.count, 1)
    }
}

private final class InterleavedRead: TaskExecutor {
    private let between: @MainActor @Sendable () async -> Void

    init(between: @escaping @MainActor @Sendable () async -> Void) {
        self.between = between
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let work = UnownedJob(job)
        Task.detached { [self] in
            await between()
            work.runSynchronously(on: asUnownedTaskExecutor())
        }
    }
}

extension OrganizationCoordinatorTests {
    // 在读档后的后台版本核对前插入另一次真实操作，避免靠文件大小或定时器制造竞态。
    private func interleaveReload(_ r: Reader, action: @escaping @MainActor () async throws -> Void) async throws {
        var step = 0
        let executor = InterleavedRead {
            step += 1
            if step == 2 {
                do { try await action() }
                catch { XCTFail("并发操作失败 \(error)") }
            }
        }
        try await withTaskExecutorPreference(executor) {
            try await r.coordinator.reload()
        }
        XCTAssertGreaterThanOrEqual(step, 2)
    }

    func testReloadRetainsOtherChapterWhenDuplicatePublishesFirst() async throws {
        let r = try await reader()
        let other = r.book.chapters[1]
        await r.organize()
        await r.coordinator.organize(other, manual: false)?.value
        XCTAssertEqual(r.coordinator.status(for: other), .local)
        r.coordinator.reset()
        try await interleaveReload(r) {
            await r.organize()
            XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        }
        XCTAssertEqual(r.coordinator.status(for: other), .local)
        XCTAssertEqual(r.transport.requests.count, 1)
    }

    func testReloadCannotRestorePreviousImportOfSamePDF() async throws {
        let original = try makeBook(lines: ["Measure temperature.\nReserve the rest."])
        let root = folder.appending(path: UUID().uuidString)
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: original.url)
        let r = try Reader(book: book, selection: text("Measure", in: book), library: library, root: root)
        await r.organize()
        XCTAssertEqual(r.coordinator.archive?.records.count, 1)
        r.coordinator.reset()
        try await interleaveReload(r) {
            let shelf = try await library.shelf()
            _ = try await library.delete(shelf)
            r.coordinator.reset()
            r.book = try await library.importPDF(from: original.url)
            r.cards = .init()
        }
        XCTAssertNil(r.coordinator.latestChapter)
        XCTAssertTrue(r.coordinator.archive?.records.isEmpty ?? true)
        XCTAssertTrue(r.transport.requests.isEmpty)
    }
}

extension OrganizationCoordinatorTests {
    func testReloadDoesNotReplaceNewerChapterVersionWhileMergingRemainingChapters() async throws {
        let r = try await reader()
        let other = r.book.chapters[1]
        await r.organize()
        await r.coordinator.organize(other, manual: false)?.value
        r.coordinator.reset()
        try await interleaveReload(r) {
            r.cards.update(r.mark) { $0.note = "ADDED" }
            await r.organize()
        }
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        XCTAssertEqual(r.coordinator.status(for: other), .local)
        XCTAssertEqual(r.coordinator.archive?.record(for: r.first.pages)?.processed.count, 2)
        XCTAssertEqual(r.transport.requests.count, 2)
    }
}

extension OrganizationCoordinatorTests {
    func testInvalidCrossingCannotTurnIntoArrivalAfterDirectionRecovers() async throws {
        let r = try await reader()
        var arrival = ChapterArrival()
        XCTAssertNil(arrival.observe(book: r.book, page: 1, bottomVisible: false, scrolling: false))
        XCTAssertNil(arrival.observe(book: r.book, page: 2, bottomVisible: false, scrolling: true, forward: false))
        XCTAssertNil(arrival.observe(book: r.book, page: 2, bottomVisible: false, scrolling: true, forward: true))
        XCTAssertNil(arrival.observe(book: r.book, page: 1, bottomVisible: false, scrolling: false))
        XCTAssertEqual(arrival.observe(book: r.book, page: 2, bottomVisible: false, scrolling: true), r.first)
    }
}

extension OrganizationCoordinatorTests {
    func testZoomBounceAndStationaryCrossingsCannotSendWhenZoomEnds() async throws {
        let r = try await reader()
        var arrival = ChapterArrival()
        func move(_ page: Int, from: CGFloat?, to y: CGFloat, zooming: Bool = false, bounce: Bool = false) async {
            if let chapter = arrival.sample(book: r.book, page: page, bottomVisible: false,
                                            previousY: from, currentY: y, zooming: zooming, zoomBouncing: bounce) {
                await r.coordinator.organize(chapter, manual: false)?.value
            }
        }
        for (zoom, bounce) in [(true, false), (false, true), (true, true), (false, false)] {
            await move(1, from: nil, to: 100)
            let y: CGFloat = zoom || bounce ? 140 : 100
            await move(2, from: 100, to: y, zooming: zoom, bounce: bounce)
            await move(2, from: y, to: y)
            await move(2, from: y, to: y + 1)
            XCTAssertNil(r.coordinator.latestChapter)
        }
        // 缩放结束后才收到跨页回调，不能将其归于同一次平移。
        await move(1, from: nil, to: 100)
        await move(1, from: 100, to: 120, zooming: true)
        await move(1, from: 120, to: 140, bounce: true)
        await move(2, from: 140, to: 160)
        XCTAssertTrue(r.transport.requests.isEmpty)
        // 后续重新起手仍然有效，同页重复采样也不丢失出发章。
        await move(1, from: nil, to: 100)
        await move(1, from: 100, to: 100)
        await move(1, from: 100, to: 110)
        await move(1, from: 110, to: 110)
        await move(2, from: 110, to: 125)
        XCTAssertEqual(r.transport.requests.count, 1)
        XCTAssertEqual(r.coordinator.latestChapter, r.first)
    }

    func testSameOffsetAloneCannotExposeLastPageBottomAsReading() async throws {
        let r = try await reader()
        var arrival = ChapterArrival()
        func move(_ old: CGFloat?, _ y: CGFloat, bottom: Bool) -> Chapter? {
            arrival.sample(book: r.book, page: 1, bottomVisible: bottom, previousY: old, currentY: y,
                           zooming: false, zoomBouncing: false)
        }
        XCTAssertNil(move(nil, 100, bottom: false))
        XCTAssertNil(move(100, 100, bottom: true))
        XCTAssertNil(move(100, 100, bottom: true))
        XCTAssertEqual(move(100, 110, bottom: true), r.first)
    }
}

extension OrganizationCoordinatorTests {
    func testArrivalStartsLocalInkAnalysisWithoutCardsAndRechecksBeforePreview() async throws {
        let r = try await reader(authorized: false)
        let first = try await addInk(r)
        r.cards = .init()
        let entered = expectation(description: "没有打开输出也开始本机识别")
        entered.assertForOverFulfill = true
        let saved = expectation(description: "未完成识别也能查看本机版")
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        r.recognize = { copy in
            let strokes = try PKDrawing(data: copy.drawingData).strokes.map(\.randomSeed)
            if strokes == [50] {
                entered.fulfill()
                for await _ in gate.stream { break }
            }
            return "本机建议 \(strokes)"
        }
        let task = try XCTUnwrap(r.coordinator.organize(r.first, manual: false))
        Task { await task.value; saved.fulfill() }
        await fulfillment(of: [entered, saved], timeout: 4)
        XCTAssertEqual(r.coordinator.status(for: r.first), .local)
        let record = try await r.disk(r.first)
        XCTAssertTrue(try XCTUnwrap(record).latest.materials.sections.flatMap(\.cards).isEmpty)
        gate.continuation.finish()
        let shown = try await r.coordinator.inkSuggestions(for: r.first)
        XCTAssertEqual(shown.map(\.copy.recognizedText), ["本机建议 [50]", "本机建议 [200]"])
        await r.organize()
        let changed = InkPage(revision: 2, geometry: first.geometry, drawingData: drawing([230]).dataRepresentation())
        _ = try await r.store.saveInk(changed, for: first.page)
        let current = try await r.coordinator.inkSuggestions(for: r.first)
        XCTAssertEqual(current.map(\.copy.recognizedText), ["本机建议 [230]"])
        XCTAssertTrue(r.transport.requests.isEmpty)
        let file = r.book.url.deletingLastPathComponent().appending(path: "organization.json")
        XCTAssertFalse(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("本机建议"))
    }

    func testArrivalKeepsCandidateRecognitionOffTheRequestAndCancelsOnReset() async throws {
        let r = try await reader()
        _ = try await addInk(r)
        r.cards.update(r.mark) { $0.attachments = [] }
        let started = expectation(description: "候选仍在分析")
        let stopped = expectation(description: "切书会中断候选分析")
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        r.recognize = { _ in
            started.fulfill()
            for await _ in gate.stream { break }
            if Task.isCancelled { stopped.fulfill() }
            return "仅供核对"
        }
        let done = expectation(description: "候选不阻断已授权的原卡整理")
        let task = try XCTUnwrap(r.coordinator.organize(r.first, manual: false))
        Task { await task.value; done.fulfill() }
        await fulfillment(of: [started, done], timeout: 4)
        XCTAssertEqual(r.transport.requests.count, 1)
        let body = try XCTUnwrap(r.transport.requests.first?.httpBody)
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("仅供核对"))
        XCTAssertEqual(r.coordinator.status(for: r.first), .ready)
        r.coordinator.reset()
        gate.continuation.finish()
        await fulfillment(of: [stopped], timeout: 4)
        XCTAssertNil(r.coordinator.latestChapter)
    }
}
