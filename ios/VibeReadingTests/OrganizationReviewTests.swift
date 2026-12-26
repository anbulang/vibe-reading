import XCTest
@testable import VibeReading

@MainActor
final class OrganizationReviewTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func sample(_ session: ReaderSession) async throws -> (OrganizationReview, InkCandidate) {
        let book = try XCTUnwrap(session.book)
        let chapter = try XCTUnwrap(session.chapter)
        let page = PageKey(bookID: book.id, index: chapter.pages.lowerBound)
        _ = try await session.store.saveInk(DrawingSample.make(1), for: page)
        await session.organize(chapter, manual: true)?.value
        let archive = try XCTUnwrap(session.organization.archive)
        let review = OrganizationReview(book: book, archive: archive, pages: chapter.pages)
        let copies = try await session.organization.inkSuggestions(for: chapter)
        return (review, try XCTUnwrap(copies.first))
    }

    func testStaleInkCannotBeAdopted() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let (review, candidate) = try await sample(session)
        let before = session.record.cards
        _ = try await session.store.saveInk(DrawingSample.make(2, empty: true), for: candidate.page)
        do {
            try await session.review(.ink(candidate, text: "旧墨迹", target: nil), in: review)
            XCTFail("已擦除的笔迹不应收录")
        } catch {}
        XCTAssertEqual(session.record.cards, before)
    }

    func testReadOnlyReviewCannotIgnoreOrAdopt() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let (review, candidate) = try await sample(session)
        session.readOnly = true
        for action in [OrganizationReview.Change.ignore(candidate), .ink(candidate, text: "", target: nil)] {
            do {
                try await session.review(action, in: review)
                XCTFail("只读不可修改")
            } catch {}
        }
        let archive = try await session.library.organizationArchive(for: candidate.page.bookID)
        XCTAssertTrue(archive.ignoredInkIDs.isEmpty)
        XCTAssertTrue(session.record.cards.items.isEmpty)
    }

    func testAdoptionPersistsWithoutChangingReadingChapterOrConversation() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let (review, candidate) = try await sample(session)
        reader.go(toPage: 2)
        try await session.review(.ink(candidate, text: "核对文字", target: nil), in: review)
        let target = try XCTUnwrap(session.record.cards.items.first)
        session.record.cards.update(target.id) { $0.conversation.draft = "未发出" }
        session.activeCardID = target.id
        session.changed()
        let page = PageKey(bookID: candidate.page.bookID, index: 1)
        _ = try await session.store.saveInk(DrawingSample.make(1), for: page)
        let suggestions = try await session.organization.inkSuggestions(for: review.book.chapters[0])
        let second = try XCTUnwrap(suggestions.first)
        try await session.review(.ink(second, text: "", target: target), in: review)
        let record = try await session.store.loadRecord(page.bookID)
        XCTAssertEqual(record?.cards[target.id]?.attachments.map(\.recognizedText), ["核对文字", nil])
        XCTAssertEqual(record?.cards[target.id]?.conversation.draft, "未发出")
        XCTAssertEqual(session.activeCardID, target.id)
        XCTAssertEqual(session.page, 2)
    }
}

extension OrganizationReviewTests {
    func testSourceAndPageJumpsOnlyDismissAnOverlaidSidebar() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let doc = try XCTUnwrap(reader.pdf.document)
        let selection = try XCTUnwrap(doc.findString("The targets are shifted by one token.", withOptions: []).last)
        let anchor = try XCTUnwrap(reader.selection.anchor(from: selection, in: doc, bookID: book.id))
        for (width, keep) in [(1024.0, true), (820.0, false)] {
            for markY: CGFloat? in [nil, 0.2, 0.9] {
                let panel = CardPanelLayout(size: CGSize(width: width, height: 800), visible: true, markY: markY)
                reader.sidebarInsets = panel.insets
                reader.view.frame.size = CGSize(width: width - (panel.wide ? panel.width : 0), height: 800)
                reader.view.layoutIfNeeded()
                XCTAssertLessThan(reader.view.bounds.width, 960)
                for target: OrganizationReview.Destination in [.source(.text(anchor)), .page(anchor.page)] {
                    reader.go(toPage: 0)
                    session.showsSidebar = true
                    session.pendingOutputLocation = target
                    reader.presentOutputLocation()
                    XCTAssertNil(session.pendingOutputLocation)
                    XCTAssertEqual(session.page, anchor.page.index)
                    XCTAssertEqual(session.showsSidebar, keep)
                }
            }
        }
    }

    func testPromptKeepsPreviousChapterAndNavigationReopensTheExactCardWithoutSending() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let (review, candidate) = try await sample(session)
        try await session.review(.ink(candidate, text: "", target: nil), in: review)
        let card = try XCTUnwrap(session.record.cards.items.first)
        reader.go(toPage: 2)
        XCTAssertEqual(session.outputChapter?.pages, 0..<2)
        let route = OrganizationRoute(bookID: review.book.id, pages: review.pages)
        let preview = try await session.outputSnapshot(route, previous: false)
        XCTAssertEqual(session.page, 2)
        try await session.openSource(.card(card), from: preview)
        reader.presentOutputLocation()
        XCTAssertEqual(session.focusedCardID, card.id)
        XCTAssertEqual(session.cardReveal?.id, card.id)
        XCTAssertTrue(session.showsSidebar)
        XCTAssertNil(session.activeCardID)
        XCTAssertNil(session.record.cards[card.id]?.chat)
        XCTAssertEqual(session.page, 0)
    }

    func testIgnoreAndRepeatAfterFailureKeepSuggestionUntilPersisted() async throws {
        let failing = ReaderSession(root: root.appending(path: "Books")) { data, url in
            if url.lastPathComponent == "reader.json",
               let record = try? JSONDecoder().decode(ReaderRecord.self, from: data),
               !record.cards.items.isEmpty { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        }
        let reader = try await testReader(in: root, pages: 5, session: failing)
        defer { reader.stop() }
        let (review, candidate) = try await sample(failing)
        do {
            try await failing.review(.ink(candidate, text: "未保存", target: nil), in: review)
            XCTFail("写入应失败")
        } catch {}
        XCTAssertTrue(failing.record.cards.items.isEmpty)
        let retry = try await failing.organization.inkSuggestions(for: review.book.chapters[0])
        XCTAssertEqual(retry.map(\.id), [candidate.id])
        try await failing.review(.ignore(candidate), in: review)
        let remaining = try await failing.organization.inkSuggestions(for: review.book.chapters[0])
        XCTAssertTrue(remaining.isEmpty)
        do {
            try await failing.review(.ink(candidate, text: "", target: nil), in: review)
            XCTFail("已忽略的笔迹不可采纳")
        } catch OrganizationStoreError.outdated {}
    }
}

extension OrganizationReviewTests {
    func testReviewLockHoldsRepliesUntilCardChangeIsPublished() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: CardSample.anchor(page: 0, book: book.id)))
        let request = ExplanationRequest(bookID: book.id, cardID: id, requestID: UUID(),
                                         quote: try XCTUnwrap(session.record.cards[id]?.source.title), question: nil)
        session.record.cards.update(id) { $0.conversation.pendingID = request.requestID }
        session.changed()
        try await session.withReviewLock {
            session.receive(request, reply: "写入期间收到的回答")
            XCTAssertTrue(session.record.cards[id]?.conversation.messages.isEmpty == true)
        }
        await session.flush()
        let disk = try await session.store.loadRecord(book.id)
        XCTAssertEqual(disk?.cards[id]?.conversation.messages.last?.text, "写入期间收到的回答")
    }
}

extension OrganizationReviewTests {
    func testIsolatedCloudSampleGeneratesGroundedSummaryAndSupplementFromActualEvidence() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let doc = try XCTUnwrap(reader.pdf.document)
        let selection = try XCTUnwrap(doc.findString("The targets are shifted by one token.", withOptions: []).first)
        let anchor = try XCTUnwrap(SelectionController().anchor(from: selection, in: doc, bookID: book.id))
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: anchor))
        let service = CloudService(root: "https://books.invalid", credentialID: UUID())
        let input = OrganizationInput(book: book, chapter: book.chapters[0], cards: session.record.cards, supplements: true)
        let prepared = try await input.prepare(service: service) { _ in nil }
        let evidence = try XCTUnwrap(prepared.evidence)
        let request = try OrganizationCloud.request(evidence, model: "sample", key: "synthetic")
        let reply = try XCTUnwrap(DebugFixture.organizationReply(request))
        let result = try OrganizationCloud.answer(data: reply, status: 200, evidence: evidence)
        let summary = try XCTUnwrap(result.items.first(where: { $0.kind == .summary }))
        XCTAssertEqual(summary.cardIDs, [id])
        XCTAssertEqual(summary.anchors.first, anchor)
        if evidence.input.sources.contains(where: { $0.kind == "passage" }) {
            let extra = try XCTUnwrap(result.items.first(where: { $0.kind == .supplement }))
            XCTAssertTrue(try XCTUnwrap(extra.anchors.first).canLocate(in: doc, bookID: book.id))
        }
    }
}

extension OrganizationReviewTests {
    func testUncertainCardOpensItsPageAndListWithoutClaimingPreciseSelection() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        var text = CardSample.anchor(page: 1, book: book.id)
        text.needsReview = true
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: text))
        await session.organize(book.chapters[0], manual: true)?.value
        let preview = try await session.outputSnapshot(.init(bookID: book.id, pages: 0..<2), previous: false)
        let card = try XCTUnwrap(preview.cards[id])
        try await session.openSource(.card(card), from: preview)
        reader.presentOutputLocation()
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.cardReveal?.id, id)
        XCTAssertEqual(session.focusedCardID, id)
        XCTAssertTrue(session.showsSidebar)
        XCTAssertNotNil(session.toast)
        if case .cardSource = session.focusOrigin { XCTFail("不可冒充核验过的选段") }
    }

    func testReadOnlyPreviewOpensOtherBooksSourceWithoutReplacingDamagedReaderFile() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let first = try XCTUnwrap(session.book)
        await session.organize(first.chapters[0], manual: true)?.value
        let file = root.appending(path: "新书.pdf")
        try SamplePDF.make(pages: 3).write(to: file)
        try await session.open(.file(file))
        let current = try XCTUnwrap(session.book)
        let damaged = first.url.deletingLastPathComponent().appending(path: "reader.json")
        let sentinel = Data("broken".utf8)
        try sentinel.write(to: damaged, options: .atomic)
        let preview = try await session.outputSnapshot(.init(bookID: first.id, pages: 0..<2), previous: false)
        XCTAssertTrue(preview.readOnly)
        XCTAssertEqual(session.book?.id, current.id)
        let source = try XCTUnwrap(preview.sections.first?.source)
        try await session.openSource(.section(source), from: preview)
        XCTAssertEqual(session.book?.id, first.id)
        XCTAssertTrue(session.readOnly)
        XCTAssertNotNil(session.pendingOutputLocation)
        await session.flush()
        XCTAssertEqual(try Data(contentsOf: damaged), sentinel)
    }
}
