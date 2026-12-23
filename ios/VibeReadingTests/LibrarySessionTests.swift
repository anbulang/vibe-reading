import PencilKit
import XCTest
@testable import VibeReading

@MainActor
final class LibrarySessionTests: XCTestCase {
    func testOutOfRangeRecordBlocksShelfAndReimportUntilChoiceAndRemainsReadOnlyOnRestart() async throws {
        try await verifyReadOnlyRecovery { record, book in
            record.position = .init(pageIndex: book.pageCount, pagePoint: .zero, fitRatio: 1)
        }
    }

    func testOutOfRangeCardWithValidProgressStaysReadOnlyOnRestart() async throws {
        try await verifyReadOnlyRecovery { record, book in
            _ = record.cards.upsert(CardSample.anchor(page: book.pageCount, book: book.id), action: .mark(.yellow))
        }
    }

    func testOutOfRangeCopyWithValidCardStaysReadOnlyOnRestart() async throws {
        try await verifyReadOnlyRecovery { record, book in
            let id = record.cards.upsert(CardSample.anchor(page: 0, book: book.id), action: .mark(.blue))
            let ink = DrawingSample.make(1)
            record.cards.update(id) {
                $0.attachments = [.init(page: .init(bookID: book.id, index: .max), region: ink.geometry.crop,
                                        geometry: ink.geometry, drawingData: ink.drawingData)]
            }
        }
    }

    private func verifyReadOnlyRecovery(damage: (inout ReaderRecord, Book) -> Void) async throws {
        let session = ReaderSession(root: root)
        let source = try file("甲", pages: 8)
        try await session.open(.file(source))
        let a = try XCTUnwrap(session.book)
        try await session.open(.file(file("乙", pages: 3)))
        let b = try XCTUnwrap(session.book)
        let recordURL = a.url.deletingLastPathComponent().appending(path: "reader.json")
        var damaged = ReaderRecord()
        damaged.revision = 5
        damaged.position = .init(pageIndex: 1, pagePoint: .zero, fitRatio: 1)
        damage(&damaged, a)
        let bytes = try JSONEncoder().encode(damaged)
        try bytes.write(to: recordURL, options: .atomic)
        let marker = root.appending(path: "current.json")
        let before = try Data(contentsOf: marker)
        for choice in [BookChoice.shelf(a.id), .file(source)] {
            do { try await session.open(choice); XCTFail("越界页码需要先确认") }
            catch LibraryError.damagedRecord { }
            XCTAssertEqual(session.book?.id, b.id)
            XCTAssertEqual(try Data(contentsOf: marker), before)
        }
        try await session.open(.file(source), allowReadOnly: true)
        XCTAssertTrue(session.readOnly)
        XCTAssertEqual(session.book?.id, a.id)
        XCTAssertEqual(session.page, 0)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        await session.flush()
        let restart = ReaderSession(root: root)
        await restart.restore()
        XCTAssertEqual(restart.book?.id, a.id)
        XCTAssertTrue(restart.readOnly)
        XCTAssertTrue(restart.record.cards.items.isEmpty)
        await restart.flush()
        XCTAssertEqual(try Data(contentsOf: recordURL), bytes)
    }

    func testLinkedInkDirectoryCannotReadOrOverwriteOtherBookEvenOnRetry() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(file("甲", pages: 2)))
        let a = try XCTUnwrap(session.book)
        try await session.open(.file(file("乙", pages: 4)))
        let b = try XCTUnwrap(session.book)
        let own = a.url.deletingLastPathComponent().appending(path: "ink")
        let other = b.url.deletingLastPathComponent().appending(path: "ink")
        let key = PageKey(bookID: a.id, index: 0)
        let protected = DrawingSample.make(1)
        _ = try await session.store.saveInk(protected, for: .init(bookID: b.id, index: 0))
        let otherFile = other.appending(path: "0.plist")
        let before = try Data(contentsOf: otherFile)
        let fm = FileManager.default
        try fm.createSymbolicLink(at: own, withDestinationURL: other)
        do { _ = try await session.store.loadInk(key); XCTFail("不能读取乙书笔迹") } catch { }
        let changed = DrawingSample.make(2)
        do { _ = try await session.store.saveInk(changed, for: key); XCTFail("不能覆盖乙书笔迹") } catch { }
        do { try await session.store.retryPending(); XCTFail("重试也不能覆盖乙书笔迹") } catch { }
        XCTAssertEqual(try Data(contentsOf: otherFile), before)
        try fm.removeItem(at: own)
        try await session.store.retryPending()
        let recovered = try await session.store.loadInk(key)
        XCTAssertEqual(recovered?.drawingData, changed.drawingData)
        XCTAssertEqual(try Data(contentsOf: otherFile), before)
    }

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
        try await session.open(.shelf(a.id), allowReadOnly: true)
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

    func testCurrentCopyLostOrReplacedKeepsDraftUntilRepairAndRelaunch() async throws {
        let session = ReaderSession(root: root)
        let fileA = try file("原书", pages: 4)
        try await session.open(.file(fileA))
        let current = try XCTUnwrap(session.book)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: current.id)))
        session.openExplanation(cardID: id)
        session.setDraft("等我回来再问", cardID: id)
        try FileManager.default.removeItem(at: current.url)
        for replacement in [false, true] {
            if replacement { try FileManager.default.copyItem(at: file("别的书", pages: 3), to: current.url) }
            do {
                try await session.open(.shelf(current.id))
                XCTFail("不能续读丢失或被替换的 PDF")
            } catch LibraryError.damaged { }
            XCTAssertEqual(session.book?.id, current.id)
            XCTAssertEqual(session.activeCardID, id)
            XCTAssertEqual(session.record.cards[id]?.conversation.draft, "等我回来再问")
        }
        try await session.open(.file(fileA))
        try await session.open(.shelf(current.id))
        XCTAssertEqual(session.activeCardID, id)
        await session.flush()
        let restart = ReaderSession(root: root)
        await restart.restore()
        XCTAssertEqual(restart.book?.id, current.id)
        XCTAssertEqual(restart.record.cards[id]?.conversation.draft, "等我回来再问")
        XCTAssertEqual(try Data(contentsOf: current.url), try Data(contentsOf: fileA))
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
        try await session.open(.shelf(b.id))
        XCTAssertTrue(session.saveFailed, "回到同一本仍可重试保存，不能先读回旧记录")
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
