import PencilKit
import XCTest
@testable import VibeReading

final class LibraryStorageTests: LibraryTestCase {
    func testSaveAndRetryCannotRecreateBookWhileRollbackIsPending() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("等待恢复", pages: 3))
        let fm = FileManager.default
        let store = ReaderStore(root: root)
        let directory = book.url.deletingLastPathComponent()
        let old = try Data(contentsOf: book.url)
        var record = ReaderRecord()
        record.revision = 1
        _ = try await store.saveRecord(record, for: book.id)

        // 书单提交失败且未能移回目录，进程尚未重新打开书库。
        let parent = root.appending(path: ".deleting")
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let moved = parent.appending(path: "\(UUID().uuidString).\(book.id)")
        try fm.moveItem(at: directory, to: moved)
        let key = PageKey(bookID: book.id, index: 1)
        let page = InkPage(revision: 1, geometry: .init(canvasToPage: .identity,
                           crop: CGRect(x: 0, y: 0, width: 360, height: 480), rotation: 0),
                           drawingData: PKDrawing().dataRepresentation())
        record.revision = 2
        record.position = .init(pageIndex: 1, pagePoint: .zero, fitRatio: 1)
        do { try await store.commitPreview(record, for: book.id); XCTFail("附件不得重新创建书籍目录") } catch { }
        do { _ = try await store.saveRecord(record, for: book.id); XCTFail("保存不得重新创建书籍目录") } catch { }
        do { _ = try await store.saveInk(page, for: key); XCTFail("笔迹不得重新创建书籍目录") } catch { }
        do { try await store.retryPending(); XCTFail("重试不得重新创建书籍目录") } catch { }
        XCTAssertFalse(fm.fileExists(atPath: directory.path))
        let pending = try await store.hasPending(for: book.id)
        XCTAssertTrue(pending)

        let restored = try await BookLibrary(root: root).current()
        XCTAssertEqual(restored?.id, book.id)
        XCTAssertEqual(try Data(contentsOf: book.url), old)
        try await store.retryPending()
        let saved = try await store.loadRecord(book.id)
        let ink = try await store.loadInk(key)
        XCTAssertEqual(saved?.position?.pageIndex, 1)
        XCTAssertEqual(ink?.drawingData, page.drawingData)
        let unfinished = await store.hasPending
        XCTAssertFalse(unfinished)
    }

    func testClosingReaderMustWaitForLastStrokeOfEarlierBook() throws {
        let ink = InkSession()
        let key = PageKey(bookID: "甲", index: 1)
        let token = ink.attach(key)
        ink.notePencil(key, token: token, awaiting: true)
        // 删除非当前的丙书不会销毁阅读器。
        try ink.beginRemoval(of: "丙", closingReader: false)
        ink.endRemoval(deleted: true)
        do {
            try ink.beginRemoval(of: "乙", closingReader: true)
            ink.endRemoval(deleted: true)
            XCTFail("删除当前乙书会释放甲书仍在等待的画布")
        } catch LibraryEditError.pendingInk { }
        ink.notePencil(key, token: token, awaiting: false)
        try ink.beginRemoval(of: "乙", closingReader: true)
        ink.endRemoval(deleted: true)
    }
}
