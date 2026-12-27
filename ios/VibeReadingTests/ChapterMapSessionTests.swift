import XCTest
@testable import VibeReading

@MainActor
final class ChapterMapSessionTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func sample(_ session: ReaderSession) async throws -> (OrganizationRoute, OrganizationSnapshot, UUID) {
        let book = try XCTUnwrap(session.book)
        let chapter = try XCTUnwrap(session.chapter)
        let id = try XCTUnwrap(session.apply(.mark(.green), to: CardSample.anchor(page: 0, book: book.id)))
        session.record.cards.update(id) {
            $0.note = "保留备注"
            $0.conversation.draft = "待发送"
        }
        session.changed()
        await session.organize(chapter, manual: true)?.value
        let route = OrganizationRoute(bookID: book.id, pages: chapter.pages)
        let snapshot = try await session.outputSnapshot(route, previous: false)
        return (route, snapshot, id)
    }

    func testMapReopensAfterMovingAndRenamingWithoutOverwritingTheDraft() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let (route, snapshot, id) = try await sample(session)
        let map = snapshot.chapterMap(supplements: false)
        XCTAssertTrue(map.canEdit)
        XCTAssertTrue(map.current)
        XCTAssertNil(map[id]?.original.chat)
        let offset = CGSize(width: 30, height: -20)
        let before = session.page
        try await session.editMap(.offset(.card(id), offset), from: snapshot)
        let moved = try await session.outputSnapshot(route, previous: false)
        XCTAssertEqual(moved.chapterMap(supplements: false).offsets[.card(id)], offset)
        XCTAssertEqual(moved.review.edition, snapshot.review.edition)
        session.record.cards.update(id) { $0.conversation.draft = "更新后的草稿" }
        session.changed()
        try await session.editMap(.title(.card(id), " 新标题 "), from: moved)
        let disk = try await session.store.loadRecord(route.bookID)
        XCTAssertEqual(disk?.cards[id]?.customTitle, "新标题")
        XCTAssertEqual(disk?.cards[id]?.note, "保留备注")
        XCTAssertEqual(disk?.cards[id]?.conversation.draft, "更新后的草稿")
        XCTAssertEqual(session.record.cards, disk?.cards)
        XCTAssertEqual(session.page, before)
        let renamed = try await session.outputSnapshot(route, previous: false)
        XCTAssertFalse(renamed.chapterMap(supplements: false).current)
        XCTAssertEqual(renamed.chapterMap(supplements: false).offsets[.card(id)], offset)

        await session.flush()
        let reopened = ReaderSession(root: root.appending(path: "Books"))
        await reopened.restore()
        XCTAssertEqual(reopened.book?.id, route.bookID)
        let restored = try await reopened.outputSnapshot(route, previous: false).chapterMap(supplements: false)
        XCTAssertEqual(restored.offsets[.card(id)], offset)
        XCTAssertEqual(restored[id]?.original.customTitle, "新标题")
        XCTAssertEqual(reopened.record.cards[id]?.conversation.draft, "更新后的草稿")
    }

    func testStaleEditionReadOnlyAndOtherBookCannotEditOrSilentlySwitch() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let (route, snapshot, id) = try await sample(session)
        session.editCard(id, title: "新版本", note: "保留备注")
        await session.organize(try XCTUnwrap(session.chapter), manual: true)?.value
        let previous = try await session.outputSnapshot(route, previous: true)
        XCTAssertFalse(previous.chapterMap(supplements: false).canEdit)
        func reject(_ shown: OrganizationSnapshot) async throws {
            for change in [ChapterMapChange.title(.card(id), "旧标题"), .resetPositions] {
                do {
                    try await session.editMap(change, from: shown)
                    XCTFail("不能修改失效快照")
                } catch OrganizationStoreError.outdated {}
            }
        }
        try await reject(snapshot)
        try await reject(previous)
        let latest = try await session.outputSnapshot(route, previous: false)
        session.readOnly = true
        try await reject(latest)
        session.readOnly = false
        let file = root.appending(path: "另一本.pdf")
        try SamplePDF.make(pages: 3).write(to: file)
        try await session.open(.file(file))
        let second = try XCTUnwrap(session.book)
        let preview = try await session.outputSnapshot(route, previous: false)
        XCTAssertFalse(preview.chapterMap(supplements: false).canEdit)
        try await reject(latest)
        try await reject(preview)
        XCTAssertEqual(session.book?.id, second.id)
        let saved = try await session.store.loadRecord(route.bookID)
        XCTAssertEqual(saved?.cards[id]?.customTitle, "新版本")
        XCTAssertNil(session.pendingOutputLocation)
    }

    func testWriteFailureLeavesOriginalTitleAndAllowsAnotherEdit() async throws {
        let session = ReaderSession(root: root.appending(path: "Books"), writer: { data, url in
            if url.lastPathComponent == "reader.json",
               try JSONDecoder().decode(ReaderRecord.self, from: data).cards.items.first?.customTitle == "写入失败" {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try AtomicFiles.write(data, to: url)
        })
        let reader = try await testReader(in: root, pages: 5, session: session)
        defer { reader.stop() }
        let (route, snapshot, id) = try await sample(session)
        do {
            try await session.editMap(.title(.card(id), "写入失败"), from: snapshot)
            XCTFail("应报告写入失败")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(session.record.cards, snapshot.cards)
        XCTAssertFalse(session.busy)
        try await session.editMap(.title(.card(id), "重试成功"), from: snapshot)
        let saved = try await session.store.loadRecord(route.bookID)
        XCTAssertEqual(saved?.cards[id]?.customTitle, "重试成功")
    }

    func testStaleInkCannotPublishNavigationButCandidateOpensWithoutAdoption() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let (route, snapshot, id) = try await sample(session)
        let page = PageKey(bookID: route.bookID, index: 0)
        _ = try await session.store.saveInk(DrawingSample.make(1), for: page)
        let candidates = try await session.organization.inkSuggestions(for: XCTUnwrap(session.chapter))
        let ink = try XCTUnwrap(candidates.first)
        try await session.openSource(.candidate(ink), from: snapshot)
        XCTAssertEqual(session.pendingOutputLocation, .source(.ink(page, ink.copy.region)))
        XCTAssertEqual(session.record.cards, snapshot.cards)
        session.pendingOutputLocation = nil
        try await session.review(.ink(ink, text: "", target: snapshot.cards[id]), in: snapshot.review)
        let preview = try await session.outputSnapshot(route, previous: false)
        let shown = try XCTUnwrap(preview.chapterMap(supplements: false)[id]?.original)
        let copy = try XCTUnwrap(shown.attachments.first)
        session.removeAttachment(copy.id, from: id)
        do {
            try await session.openSource(.attachment(shown, copy), from: preview)
            XCTFail("不能沿用已移除的手写入口")
        } catch OrganizationStoreError.outdated {}
        XCTAssertNil(session.pendingOutputLocation)
    }
}

extension ChapterMapSessionTests {
    func testPendingReaderSavePreventsLayoutCommit() async throws {
        let session = ReaderSession(root: root.appending(path: "Books"), writer: { data, url in
            if url.lastPathComponent == "reader.json",
               try JSONDecoder().decode(ReaderRecord.self, from: data).cards.items.first != nil {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try AtomicFiles.write(data, to: url)
        })
        let reader = try await testReader(in: root, pages: 5, session: session)
        defer { reader.stop() }
        let (route, snapshot, id) = try await sample(session)
        do {
            try await session.editMap(.offset(.card(id), CGSize(width: 20, height: 30)), from: snapshot)
            XCTFail("有未落盘的原卡时不能保存布局")
        } catch LibraryError.unsaved {}
        let archive = try await session.library.organizationArchive(for: route.bookID)
        XCTAssertEqual(archive.record(for: route.pages), snapshot.review.record)
        XCTAssertTrue(session.saveFailed)
        XCTAssertFalse(session.busy)
    }

    func testSnapshotFromAnotherSessionCannotEditOrPublishNavigation() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let (_, snapshot, id) = try await sample(reader.session)
        await reader.session.flush()
        let reopened = ReaderSession(root: root.appending(path: "Books"))
        await reopened.restore()
        XCTAssertEqual(reopened.book?.id, snapshot.review.book.id)
        do {
            try await reopened.editMap(.resetPositions, from: snapshot)
            XCTFail("重开后必须重新读取脑图")
        } catch OrganizationStoreError.outdated {}
        let shown = try XCTUnwrap(snapshot.cards[id])
        do {
            try await reopened.openSource(.card(shown), from: snapshot)
            XCTFail("旧会话不可发布定位")
        } catch OrganizationStoreError.outdated {}
        XCTAssertNil(reopened.pendingOutputLocation)
    }
}

extension ChapterMapSessionTests {
    func testMapFixtureIsolatesResumeAndBuildsTheTwoRealSelections() async throws {
        let suite = "vr.map.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func open(_ mode: String, _ extra: [String]) throws -> DebugFixture {
            try XCTUnwrap(DebugFixture.open(arguments: ["-vr-fixture", mode] + extra, defaults: defaults))
        }
        let ordinary = try open("fresh", [])
        let sample = try open("fresh", ["-vr-map"])
        let automation = try open("fresh", ["-vr-map", "-vr-automation"])
        XCTAssertNotEqual(ordinary.root, sample.root)
        XCTAssertNotEqual(automation.root, sample.root)
        XCTAssertEqual(try open("resume", []).root, ordinary.root)
        XCTAssertEqual(try open("resume", ["-vr-map", "-vr-automation"]).root, automation.root)
        XCTAssertEqual(try open("resume", ["-vr-map", "-vr-cloud"]).root, sample.root)
        let invalid = try XCTUnwrap(DebugFixture.open(arguments: ["-vr-map"], defaults: defaults))
        XCTAssertFalse(invalid.fresh)
        XCTAssertTrue(invalid.root.path.hasPrefix(URL.temporaryDirectory.path))
        XCTAssertFalse(invalid.makeSession().cloudSettings.hasKey)

        let reader = sample.makeSession()
        await sample.prepare(reader)
        let book = try XCTUnwrap(reader.book)
        let route = OrganizationRoute(bookID: book.id, pages: 0..<2)
        let snapshot = try await reader.outputSnapshot(route, previous: false)
        let map = snapshot.chapterMap(supplements: reader.cloudSettings.supplementsEnabled)
        XCTAssertEqual(map.cards.map(\.source.page.index), [0, 1])
        let link = try XCTUnwrap(map.relations.first?.suggestion)
        XCTAssertEqual(link.kind, .support)
        XCTAssertEqual(link.from.anchor.page.index, 0)
        XCTAssertEqual(link.to.anchor.page.index, 1)
        XCTAssertEqual(link.from.anchor.quote, link.to.anchor.quote)
        XCTAssertEqual(map[link.from.cardID]?.dialogue().last?.unanswered, true)
        XCTAssertEqual(map[link.from.cardID]?.original.attachments.first?.page.index, 1)
        XCTAssertFalse(try XCTUnwrap(reader.record.cards[link.from.cardID]).conversation.draft.isEmpty)
        try await reader.editMap(.connect(.contrast, from: link.from.cardID, to: link.to.cardID), from: snapshot)
        let resume = try open("resume", ["-vr-map"])
        let reopened = resume.makeSession()
        await resume.prepare(reopened)
        let read = try await reopened.outputSnapshot(route, previous: false)
        let relations = read.chapterMap(supplements: reopened.cloudSettings.supplementsEnabled).relations
        XCTAssertEqual(relations.filter { $0.origin == .manual }.map(\.kind), [.contrast])
        XCTAssertEqual(relations.filter { $0.origin == .suggested }.map(\.kind), [.support])
    }
}

extension ChapterMapSessionTests {
    func testSuccessfulEditWithFailedReloadRequiresReadOnlyRecoveryInsteadOfResubmitting() async throws {
        let trigger = root.appending(path: "暂时不可读")
        let staged = root.appending(path: "新存档.json")
        let session = ReaderSession(root: root.appending(path: "Books"), writeOrganization: { data, url in
            try AtomicFiles.write(data, to: url)
            if FileManager.default.fileExists(atPath: trigger.path) {
                try FileManager.default.moveItem(at: url, to: staged)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            }
        })
        let reader = try await testReader(in: root, pages: 5, session: session)
        defer { reader.stop() }
        let (route, snapshot, id) = try await sample(session)
        var display = OrganizationOutputState()
        let generation = display.begin()
        display.receive(snapshot, for: generation)
        try Data().write(to: trigger)
        let node = ChapterMap.Node.card(id)
        let offset = CGSize(width: 43, height: -21)
        let result = try await session.editMap(.offset(node, offset), from: snapshot)
        XCTAssertEqual(result, .savedAwaitingRead)
        XCTAssertTrue(display.mapDidSave(result, from: generation))
        XCTAssertFalse(display.canPersist(generation))
        XCTAssertEqual(display.snapshot?.editable, false)
        XCTAssertFalse(session.busy)
        let archive = snapshot.review.book.url.deletingLastPathComponent().appending(path: "organization.json")
        try FileManager.default.removeItem(at: trigger)
        try FileManager.default.removeItem(at: archive)
        try FileManager.default.moveItem(at: staged, to: archive)
        let retry = display.begin()
        display.receive(try await session.outputSnapshot(route, previous: false), for: retry)
        XCTAssertTrue(display.canPersist(retry))
        XCTAssertEqual(display.snapshot?.chapterMap(supplements: false).offsets[node], offset)
        let fresh = try XCTUnwrap(display.snapshot)
        let updated = try await session.editMap(.resetPosition(node), from: fresh)
        XCTAssertEqual(updated, .saved)
    }
}
