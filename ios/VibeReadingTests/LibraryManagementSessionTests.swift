import PencilKit
import XCTest
@testable import VibeReading

@MainActor
final class LibraryManagementSessionTests: LibraryTestCase {
    func testLibraryImportPreservesOpenConversationAndDraft() async throws {
        let session = ReaderSession(root: root)
        let reader = try await testReader(in: folder, pages: 5, session: session)
        defer { reader.stop() }
        let current = try XCTUnwrap(session.book)
        let currentID = current.id
        let document = try XCTUnwrap(reader.pdf.document)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: currentID)))
        session.openExplanation(cardID: id)
        session.setDraft("继续问这一段", cardID: id)
        let new = try sample("待阅读", pages: 4)
        let result = await session.library.importPDFs([current.url, new, new])
        XCTAssertEqual(result.imported.map(\.fileName), ["待阅读.pdf"])
        XCTAssertEqual(result.skipped.count, 2)
        XCTAssertEqual(session.book?.id, currentID)
        XCTAssertTrue(reader.pdf.document === document)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "继续问这一段")
        await session.flush()
        let resumed = ReaderSession(root: root)
        await resumed.restore()
        XCTAssertEqual(resumed.book?.id, currentID)
        XCTAssertEqual(resumed.record.cards[id]?.conversation.draft, "继续问这一段")
        let after = try await resumed.library.catalog()
        XCTAssertEqual(after, result.catalog)
    }

    func testFirstLibraryImportDoesNotOpenABookOnRelaunch() async throws {
        let session = ReaderSession(root: root)
        let file = try sample("新资料", pages: 3)
        let result = await session.library.importPDFs([file])
        XCTAssertEqual(result.imported.count, 1)
        XCTAssertNil(session.book)
        let resumed = ReaderSession(root: root)
        await resumed.restore()
        XCTAssertNil(resumed.book)
        let id = try XCTUnwrap(result.importedIDs.first)
        try await resumed.open(.shelf(id))
        XCTAssertEqual(resumed.book?.title, "新资料")
    }

    func testMissingCurrentCopyDirectsReaderToOpenOriginalWhileBatchImportSkipsIt() async throws {
        let file = try sample("续读", pages: 3)
        let book = try await BookLibrary(root: root).importPDF(from: file)
        try FileManager.default.moveItem(at: book.url, to: folder.appending(path: "另存.pdf"))
        let session = ReaderSession(root: root)
        await session.restore()
        XCTAssertNil(session.book)
        let message = try XCTUnwrap(session.message)
        XCTAssertTrue(message.contains("书库"))
        XCTAssertTrue(message.contains("「添加 PDF」→「打开一本」"))
        XCTAssertFalse(message.contains("欢迎页"))
        let result = await session.library.importPDFs([file])
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertNil(session.book)
        await session.load(file)
        XCTAssertEqual(session.book?.id, book.id)
    }

    func testBatchDeleteOthersPreservesLiveDocumentDraftAndResumeTarget() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("甲", pages: 2)))
        try await session.open(.file(sample("乙", pages: 3)))
        let reader = try await testReader(in: folder, pages: 5, session: session)
        defer { reader.stop() }
        let current = try XCTUnwrap(session.book)
        let document = try XCTUnwrap(reader.pdf.document)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: current.id)))
        session.openExplanation(cardID: id)
        session.setDraft("未发送的追问", cardID: id)
        let before = try await session.library.shelf()
        let result = try await session.deleteBooks(Array(before.dropFirst()))
        XCTAssertEqual(result.books.map(\.id), [current.id])
        XCTAssertEqual(session.book?.id, current.id)
        XCTAssertTrue(reader.pdf.document === document)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "未发送的追问")
        await session.flush()
        let resumed = ReaderSession(root: root)
        await resumed.restore()
        XCTAssertEqual(resumed.book?.id, current.id)
        XCTAssertEqual(resumed.record.cards[id]?.conversation.draft, "未发送的追问")
    }

    func testBatchIncludingReaderWaitsForLastStrokeAndDiscardsOnlyConfirmedCanvases() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("保留", pages: 5)))
        let keep = try XCTUnwrap(session.book)
        let files = try [sample("甲", pages: 2), sample("乙", pages: 3)]
        try await session.open(.file(files[0]))
        let a = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        let ta = session.ink.attach(a)
        session.ink.notePencil(a, token: ta, awaiting: true)
        try await session.open(.file(files[1]))
        let b = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        let tb = session.ink.attach(b)
        let books = try await session.library.shelf()
        let batch = Array(books.prefix(2))
        do { _ = try await session.deleteBooks(batch); XCTFail("末笔未完成不允许删除任何一本") }
        catch LibraryEditError.pendingInk { }
        let intact = try await session.library.shelf()
        XCTAssertEqual(intact, books)
        XCTAssertEqual(session.book?.id, b.bookID)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: a, token: ta))
        session.ink.notePencil(a, token: ta, awaiting: false)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: b, token: tb))
        let result = try await session.deleteBooks(batch)
        XCTAssertEqual(result.books.map(\.id), [keep.id])
        XCTAssertNil(session.book)
        XCTAssertNil(session.ink.snapshot(a))
        XCTAssertNil(session.ink.snapshot(b))
        await session.restore()
        XCTAssertNil(session.book)
        try await session.open(.file(files[0]))
        XCTAssertFalse(session.ink.accept(DrawingSample.make(2), for: a, token: ta))
        XCTAssertFalse(session.ink.accept(DrawingSample.make(2), for: b, token: tb))
        let saved = try await session.store.loadInk(a)
        XCTAssertNil(saved)
    }

    func testLateInkConflictOnPreviousBookProtectsItsBatchAndLeavesOtherBooksEditable() async throws {
        try await checkLateInkConflict(deleteCurrentInBatch: false)
    }

    func testLateInkConflictDoesNotBlockRemovingBatchIncludingSavedCurrentBook() async throws {
        try await checkLateInkConflict(deleteCurrentInBatch: true)
    }

    private func checkLateInkConflict(deleteCurrentInBatch: Bool) async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("有冲突", pages: 2)))
        let old = try XCTUnwrap(session.book)
        let key = PageKey(bookID: old.id, index: 0)
        let token = session.ink.attach(key)
        try await session.open(.file(sample("可删除", pages: 3)))
        try await session.open(.file(sample("正在读", pages: 4)))
        let current = try XCTUnwrap(session.book)
        let before = try await session.library.shelf()
        let others = before.filter { $0.id != current.id }
        XCTAssertEqual(others.count, 2)
        let disk = ReaderStore(root: root)
        _ = try await disk.saveInk(DrawingSample.make(4), for: key)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: key, token: token))
        await session.ink.flush()
        do {
            _ = try await session.deleteBooks(others)
            XCTFail("上一本书迟到的笔迹与磁盘冲突，整批删除都应中止")
        } catch LibraryError.unsaved { }
        let after = try await session.library.shelf()
        XCTAssertEqual(after, before)
        XCTAssertTrue(session.saveFailed)
        let result: BookDeletion
        if deleteCurrentInBatch {
            result = try await session.deleteBooks(before.filter { $0.id != old.id })
        } else {
            let removed = try await session.deleteBook(XCTUnwrap(others.first { $0.id != old.id }))
            XCTAssertEqual(Set(removed.books.map(\.id)), [old.id, current.id])
            XCTAssertEqual(session.book?.id, current.id)
            result = try await session.deleteBook(XCTUnwrap(removed.books.first { $0.id == current.id }))
        }
        XCTAssertEqual(result.books.map(\.id), [old.id])
        XCTAssertNil(session.book)
        await session.retry()
        XCTAssertTrue(session.saveFailed)
        XCTAssertNotNil(session.message)
        do {
            _ = try await session.deleteBooks(result.books)
            XCTFail("关闭其他书后仍须保护冲突的笔迹")
        } catch LibraryError.unsaved { }
        let saved = try await disk.loadInk(key)
        XCTAssertEqual(saved?.revision, 4)
    }

    func testStaleBatchDoesNotRevokeCurrentInkOrLoseDraft() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("甲", pages: 3)))
        try await session.open(.file(sample("乙", pages: 4)))
        let current = try XCTUnwrap(session.book)
        let page = PageKey(bookID: current.id, index: 0)
        let token = session.ink.attach(page)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: current.id)))
        session.openExplanation(cardID: id)
        session.setDraft("保留", cardID: id)
        let books = try await session.library.shelf()
        let updated = try await session.renameBook(books[1], to: "已改名")
        do { _ = try await session.deleteBooks(books); XCTFail("整批需要重新确认") }
        catch LibraryEditError.stale { }
        let latest = try await session.library.shelf()
        XCTAssertEqual(latest, updated)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(session.book?.id, current.id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "保留")
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: page, token: token))
        await session.flush()
    }

    func testPinAndSortingKeepCurrentDocumentAndDraftAfterStaleAction() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("另一册", pages: 3)))
        let reader = try await testReader(in: folder, pages: 5, session: session)
        defer { reader.stop() }
        let book = try XCTUnwrap(session.book)
        let document = try XCTUnwrap(reader.pdf.document)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: book.id)))
        session.openExplanation(cardID: id)
        session.setDraft("还没发送", cardID: id)
        let before = try await session.library.shelf()
        let other = try XCTUnwrap(before.last)
        let pinned = try await session.library.setPinned(true, for: other)
        for field in LibrarySort.Field.allCases {
            let visible = LibraryCatalog(books: pinned).visible(in: .all, sort: LibrarySort(field))
            XCTAssertEqual(visible.first?.id, other.id)
        }
        do {
            _ = try await session.library.setPinned(true, for: other)
            XCTFail("旧书目需要刷新")
        } catch LibraryEditError.stale { }
        XCTAssertEqual(session.book?.id, book.id)
        XCTAssertTrue(reader.pdf.document === document)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "还没发送")
        await session.flush()
        let reopened = ReaderSession(root: root)
        await reopened.restore()
        XCTAssertEqual(reopened.book?.id, book.id)
        XCTAssertEqual(reopened.record.cards[id]?.conversation.draft, "还没发送")
    }

    func testDeletedBookCannotReattachAnOldCanvasWhenOpeningTheSamePDF() async throws {
        let reader = try await testReader(in: folder)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layers = reader.overlays
        let old = try XCTUnwrap(layers.pdfView(reader.pdf, overlayViewFor: page) as? InkCanvas)
        try await session.open(.file(sample("另一本", pages: 7)))
        let shelf = try await session.library.shelf()
        _ = try await session.deleteBook(XCTUnwrap(shelf.last))
        XCTAssertNil(old.provider)
        XCTAssertNil(layers.pdfView(reader.pdf, overlayViewFor: page))
        try await session.open(.file(folder.appending(path: "demo.pdf")))
        XCTAssertFalse(session.ink.accept(DrawingSample.make(1), for: old.key, token: old.token))
    }

    func testFailedSaveOnCurrentAllowsFreeingSpaceByDeletingOtherBook() async throws {
        let session = ReaderSession(root: root, writer: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        try await session.open(.file(sample("旧书", pages: 4)))
        try await session.open(.file(sample("正在读", pages: 3)))
        session.savePosition(.init(pageIndex: 2, pagePoint: .zero, fitRatio: 1))
        await session.flush()
        XCTAssertTrue(session.saveFailed)
        let shelf = try await session.library.shelf()
        let result = try await session.deleteBook(XCTUnwrap(shelf.last))
        XCTAssertEqual(result.books.map(\.title), ["正在读"])
        XCTAssertTrue(session.saveFailed)
        XCTAssertEqual(session.record.position?.pageIndex, 2)
        let pending = await session.store.hasPending
        XCTAssertTrue(pending)
    }
    func testRenameAndDeleteNamesakeKeepDocumentChatAndLiveDraft() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("旧书", pages: 3)))
        let reader = try await testReader(in: folder, pages: 5, session: session)
        defer { reader.stop() }
        let original = try XCTUnwrap(session.book)
        let document = try XCTUnwrap(reader.pdf.document)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: original.id)))
        session.record.cards.update(id) { $0.conversation.append(.reader, text: "原对话", quote: nil) }
        session.openExplanation(cardID: id)
        session.setDraft("未发送的追问", cardID: id)
        let before = try await session.library.shelf()
        let renamed = try await session.renameBook(XCTUnwrap(before.first), to: "  同名书  ")
        let both = try await session.renameBook(XCTUnwrap(renamed.last), to: "同名书")
        XCTAssertEqual(both.map(\.id), before.map(\.id))
        XCTAssertEqual(both.map(\.title), ["同名书", "同名书"])
        let result = try await session.deleteBook(XCTUnwrap(both.last))
        XCTAssertEqual(result.books.map(\.id), [original.id])
        XCTAssertEqual(session.book?.title, "同名书")
        reader.open(try XCTUnwrap(session.book))
        XCTAssertTrue(reader.pdf.document === document)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertTrue(session.showsSidebar)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "未发送的追问")
        await session.flush()
        let restart = ReaderSession(root: root)
        await restart.restore()
        XCTAssertEqual(restart.book?.title, "同名书")
        XCTAssertEqual(restart.record.cards[id]?.conversation.draft, "未发送的追问")
    }

    func testDeleteCurrentDiscardsSessionAndLateCallbacksAndReimportIsFresh() async throws {
        let session = ReaderSession(root: root)
        let source = try sample("目标", pages: 4)
        try await session.open(.file(source))
        let original = try XCTUnwrap(session.book)
        var draft = ChapterDraft(book: original)
        try draft.apply(.split(title: "手动", firstPage: 2), at: 0)
        try await session.saveChapters(draft)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 1, book: original.id)))
        let request = ExplanationRequest(bookID: original.id, cardID: id, requestID: UUID(), quote: "原文", question: nil)
        session.record.cards.update(id) { $0.conversation.pendingID = request.requestID }
        session.openExplanation(cardID: id)
        session.setDraft("未发送", cardID: id)
        session.page = 1
        session.savePosition(.init(pageIndex: 1, pagePoint: .init(x: 45, y: 60), fitRatio: 1.5))
        let page = PageKey(bookID: original.id, index: 1)
        let token = session.ink.attach(page)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: page, token: token))

        let shelf = try await session.library.shelf()
        let result = try await session.deleteBook(XCTUnwrap(shelf.first))
        XCTAssertTrue(result.books.isEmpty)
        XCTAssertNil(session.book)
        XCTAssertNil(session.activeCardID)
        XCTAssertNil(session.focusedCardID)
        XCTAssertNil(session.ink.snapshot(page))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.record.position)
        XCTAssertFalse(session.showsSidebar)
        XCTAssertEqual(session.page, 0)
        XCTAssertTrue(session.canNavigate)

        session.receive(request, reply: "迟到的解释")
        XCTAssertFalse(session.ink.accept(DrawingSample.make(2), for: page, token: token))
        session.ink.enqueue(PKDrawing(), geometry: DrawingSample.geometry, revision: 3, key: page, token: token)
        await session.retry()
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.url.deletingLastPathComponent().path))
        let restart = ReaderSession(root: root)
        await restart.restore()
        XCTAssertNil(restart.book)
        try await session.open(.file(source))
        session.receive(request, reply: "重导后的迟到回复")
        XCTAssertFalse(session.ink.accept(DrawingSample.make(4), for: page, token: token))
        XCTAssertEqual(session.book?.id, original.id)
        XCTAssertNil(session.book?.chapterRevision)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.record.position)
        let restored = try await session.store.loadInk(page)
        XCTAssertNil(restored)
    }

    func testUnfinishedStrokeOnPreviousBookBlocksOnlyItsDeletionUntilSettled() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("甲", pages: 3)))
        let old = try XCTUnwrap(session.book)
        let page = PageKey(bookID: old.id, index: 0)
        let token = session.ink.attach(page)
        session.ink.notePencil(page, token: token, awaiting: true)
        try await session.open(.file(sample("乙", pages: 2)))
        let books = try await session.library.shelf()
        let previous = try XCTUnwrap(books.last)
        do { _ = try await session.deleteBook(previous); XCTFail("必须等待末笔") }
        catch LibraryEditError.pendingInk { }
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.url.path))
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: page, token: token))
        session.ink.notePencil(page, token: token, awaiting: false)
        let result = try await session.deleteBook(previous)
        XCTAssertEqual(result.books.map(\.id), [try XCTUnwrap(session.book?.id)])
        XCTAssertFalse(session.ink.accept(DrawingSample.make(2), for: page, token: token))
        XCTAssertFalse(session.inkSaving)
    }

    func testFailedSavePreventsDeletionUntilRetryAndStaleRequestDoesNotRevokeInk() async throws {
        let full = folder.appending(path: "simulate-full")
        let session = ReaderSession(root: root, writer: { data, url in
            if FileManager.default.fileExists(atPath: full.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        })
        try await session.open(.file(sample("书", pages: 2)))
        let books = try await session.library.shelf()
        let target = try XCTUnwrap(books.first)
        let key = PageKey(bookID: target.id, index: 0)
        let token = session.ink.attach(key)
        let before = try Data(contentsOf: marker)
        try Data().write(to: full)
        session.savePosition(.init(pageIndex: 1, pagePoint: .zero, fitRatio: 1))
        do { _ = try await session.deleteBook(target); XCTFail("应当先保存") }
        catch LibraryError.unsaved { }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertTrue(session.saveFailed)
        XCTAssertEqual(session.book?.id, target.id)
        try FileManager.default.removeItem(at: full)
        await session.retry()
        let latest = try await session.renameBook(target, to: "改过的书名")
        do { _ = try await session.deleteBook(target); XCTFail("不能执行过期确认") }
        catch LibraryEditError.stale { }
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: key, token: token))
        session.savePosition(.init(pageIndex: 0, pagePoint: .zero, fitRatio: 1))
        await session.flush()
        let record = try await session.store.loadRecord(target.id)
        XCTAssertEqual(record?.position?.pageIndex, 0)
        let result = try await session.deleteBook(XCTUnwrap(latest.first))
        XCTAssertTrue(result.books.isEmpty)
    }

    func testBusyDrawingOrLassoCannotEditShelf() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("书", pages: 2)))
        let books = try await session.library.shelf()
        let target = try XCTUnwrap(books.first)
        for activity in [PenActivity.idle, .drawing, .lasso] {
            session.tools.activity = activity
            session.busy = activity == .idle
            do { _ = try await session.renameBook(target, to: "变更"); XCTFail("不能并行改名") }
            catch LibraryError.busy { }
            do { _ = try await session.deleteBook(target); XCTFail("不能并行删除") }
            catch LibraryError.busy { }
            session.busy = false
        }
        let after = try await session.library.shelf()
        XCTAssertEqual(after, books)
    }

    func testReadOnlyPositionSurvivesReturnFromLibraryWithoutOverwritingBrokenRecord() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("只读样书", pages: 4)))
        let book = try XCTUnwrap(session.book)
        let bytes = Data("保留这份记录".utf8)
        try bytes.write(to: recordURL(book))
        let restart = ReaderSession(root: root)
        await restart.restore()
        XCTAssertTrue(restart.readOnly)
        let position = ReadingPosition(pageIndex: 2, pagePoint: .init(x: 100, y: 200), fitRatio: 2)
        restart.savePosition(position)
        try await restart.open(.shelf(book.id))
        XCTAssertEqual(restart.record.position, position)
        await restart.flush()
        XCTAssertEqual(try Data(contentsOf: recordURL(book)), bytes)
        let next = ReaderSession(root: root)
        await next.restore()
        XCTAssertNil(next.record.position)
    }

    func testDeletingReadOnlyCurrentDoesNotAutoOpenRemainingBook() async throws {
        let session = ReaderSession(root: root)
        try await session.open(.file(sample("保留", pages: 4)))
        try await session.open(.file(sample("损坏", pages: 2)))
        let damaged = try XCTUnwrap(session.book)
        try Data("损坏".utf8).write(to: recordURL(damaged))
        let restart = ReaderSession(root: root)
        await restart.restore()
        XCTAssertTrue(restart.readOnly)
        let shelf = try await restart.library.shelf()
        let result = try await restart.deleteBook(XCTUnwrap(shelf.first))
        XCTAssertEqual(result.books.map(\.title), ["保留"])
        XCTAssertNil(restart.book)
        XCTAssertFalse(restart.readOnly)
        XCTAssertNil(restart.message)
        await restart.restore()
        XCTAssertNil(restart.book)
        try await restart.open(.shelf(XCTUnwrap(result.books.first?.id)))
        XCTAssertEqual(restart.book?.title, "保留")
    }
}
