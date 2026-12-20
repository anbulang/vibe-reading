import PencilKit
import XCTest
@testable import VibeReading

@MainActor
final class LibrarySessionTests: XCTestCase {
    func testBrokenRecordDoesNotSwitchBooksWithoutReadOnlyChoice() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(file("甲", pages: 2)))
        let a = try XCTUnwrap(session.book)
        try await session.open(.file(file("乙", pages: 4)))
        let b = try XCTUnwrap(session.book)
        let badRecord = a.url.deletingLastPathComponent().appending(path: "reader.json")
        let bytes = Data("损坏的阅读记录".utf8)
        try bytes.write(to: badRecord)
        let marker = root.appending(path: "current.json")
        let before = try Data(contentsOf: marker)
        do {
            try await session.open(.shelf(a.id))
            XCTFail("记录损坏时读者应能留在原书")
        } catch LibraryError.damagedRecord { }
        XCTAssertEqual(session.book?.id, b.id)
        XCTAssertFalse(session.readOnly)
        XCTAssertEqual(try Data(contentsOf: marker), before)
        try await session.open(.shelf(a.id, allowReadOnly: true))
        XCTAssertEqual(session.book?.id, a.id)
        XCTAssertTrue(session.readOnly)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        try await session.open(.shelf(b.id))
        XCTAssertFalse(session.readOnly)
        XCTAssertEqual(try Data(contentsOf: badRecord), bytes)
    }

    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var root: URL { folder.appending(path: "Books") }

    private func file(_ name: String, pages: Int) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: name + ".pdf")
        try SamplePDF.make(pages: pages).write(to: url)
        return url
    }

    func testSwitchRestoresEachBooksPositionChaptersCardsAndInk() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(file("第一本", pages: 5)))
        let first = try XCTUnwrap(session.book)
        var draft = ChapterDraft(book: first)
        try draft.apply(.split(title: "另起一章", firstPage: 2), at: 0)
        try await session.saveChapters(draft)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 1, book: first.id)))
        session.record.cards.update(id) { $0.conversation.append(.reader, text: "我的问题", quote: nil) }
        session.openExplanation(cardID: id)
        session.setDraft("回头再问", cardID: id)
        let key = PageKey(bookID: first.id, index: 1)
        let originalInk = DrawingSample.make(1)
        _ = try await session.store.saveInk(originalInk, for: key)
        let position = ReadingPosition(pageIndex: 1, pagePoint: .init(x: 135, y: 610), fitRatio: 1.75)
        session.savePosition(position)
        session.tools.choose(.pen)
        session.tools.color = .green

        try await session.open(.file(file("第二本", pages: 4)))
        let second = try XCTUnwrap(session.book)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertNil(session.activeCardID)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertEqual(session.page, 0)
        XCTAssertFalse(session.showsSidebar)
        let blank = try await session.store.loadInk(.init(bookID: second.id, index: 1))
        XCTAssertNil(blank)
        let another = ReadingPosition(pageIndex: 3, pagePoint: .init(x: 42, y: 744), fitRatio: 1)
        session.savePosition(another)

        try await session.open(.shelf(first.id))
        XCTAssertEqual(session.record.position, position)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.chapter?.title, "另起一章")
        XCTAssertEqual(session.chapterItems.first?.id, id)
        XCTAssertEqual(session.chapterItems.first?.conversation.draft, "回头再问")
        XCTAssertEqual(session.chapterItems.first?.conversation.messages.last?.text, "我的问题")
        XCTAssertEqual(session.tools.current, .pen)
        XCTAssertEqual(session.tools.color, .green)
        XCTAssertTrue(session.showsSidebar)
        let ink = try await session.store.loadInk(key)
        XCTAssertEqual(ink?.drawingData, originalInk.drawingData)
        let restart = ReaderSession(root: root)
        await restart.restore()
        XCTAssertEqual(restart.book?.id, first.id)
        XCTAssertEqual(restart.record.position, position)
        try await restart.open(.shelf(second.id))
        XCTAssertEqual(restart.record.position, another)
        XCTAssertEqual(restart.page, 3)
        XCTAssertTrue(restart.chapterItems.isEmpty)
    }

    func testChoosingCurrentOrMissingBookPreservesLiveDocumentAndConversation() async throws {
        let reader = try await testReader(in: folder, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let first = try XCTUnwrap(session.book)
        let pdf = try XCTUnwrap(reader.pdf.document)
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: CardSample.anchor(page: 0, book: first.id)))
        session.record.cards.update(id) { $0.conversation.append(.reader, text: "原对话", quote: nil) }
        session.openExplanation(cardID: id)
        session.setDraft("未发送", cardID: id)
        let marker = root.appending(path: "current.json")
        let before = try Data(contentsOf: marker)
        try await session.open(.shelf(first.id))
        do {
            try await session.open(.shelf(String(repeating: "a", count: 64)))
            XCTFail("不能打开不存在的副本")
        } catch { }
        reader.open(try XCTUnwrap(session.book))
        XCTAssertTrue(reader.pdf.document === pdf)
        XCTAssertEqual(session.book?.id, first.id)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "未发送")
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertTrue(session.canNavigate)
    }

    func testFailedOutgoingSaveBlocksSwitchUntilRetry() async throws {
        let marker = folder.appending(path: "simulate-full")
        let session = ReaderSession(root: root, writer: { data, url in
            if FileManager.default.fileExists(atPath: marker.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        })
        try await session.open(.file(file("甲", pages: 2)))
        let a = try XCTUnwrap(session.book)
        try await session.open(.file(file("乙", pages: 4)))
        let b = try XCTUnwrap(session.book)
        let position = ReadingPosition(pageIndex: 3, pagePoint: .init(x: 20, y: 40), fitRatio: 1.1)
        try Data().write(to: marker)
        session.savePosition(position)
        do { try await session.open(.shelf(a.id)); XCTFail("未保存时不能换书") } catch { }
        XCTAssertEqual(session.book?.id, b.id)
        XCTAssertTrue(session.saveFailed)
        XCTAssertEqual(session.record.position, position)
        let current = try await session.library.current()
        XCTAssertEqual(current?.id, b.id)
        try FileManager.default.removeItem(at: marker)
        await session.retry()
        try await session.open(.shelf(a.id))
        XCTAssertEqual(session.book?.id, a.id)
        try await session.open(.shelf(b.id))
        XCTAssertEqual(session.record.position, position)
    }

    func testBusyDrawingAndLassoCannotStartAnotherSwitch() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(file("甲", pages: 2)))
        let a = try XCTUnwrap(session.book)
        try await session.open(.file(file("乙", pages: 3)))
        let b = try XCTUnwrap(session.book)
        for activity in [PenActivity.idle, .drawing, .lasso] {
            session.tools.activity = activity
            session.busy = activity == .idle
            do { try await session.open(.shelf(a.id)); XCTFail("重复换书或笔操作不应成功") } catch { }
            XCTAssertEqual(session.book?.id, b.id)
            let current = try await session.library.current()
            XCTAssertEqual(current?.id, b.id)
            session.busy = false
        }
        session.tools.activity = .idle
        XCTAssertTrue(session.canNavigate)
    }
}
