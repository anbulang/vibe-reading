import PencilKit
import XCTest
@testable import VibeReading

final class LibraryStorageTests: LibraryTestCase {
    func testBatchRemovalProtectsEverySelectedTokenAndReleasesOnFailure() throws {
        let ink = InkSession()
        let a = PageKey(bookID: "甲", index: 1)
        let b = PageKey(bookID: "乙", index: 0)
        let c = PageKey(bookID: "保留", index: 1)
        let first = ink.attach(a)
        let second = ink.attach(b)
        let other = ink.attach(c)
        let page = InkPage(revision: 1, geometry: .init(canvasToPage: .identity,
                           crop: CGRect(x: 0, y: 0, width: 360, height: 480), rotation: 0),
                           drawingData: PKDrawing().dataRepresentation())
        try ink.beginRemoval(of: ["甲", "乙"], closingReader: false)
        XCTAssertFalse(ink.accept(page, for: a, token: first))
        XCTAssertFalse(ink.accept(page, for: b, token: second))
        XCTAssertTrue(ink.accept(page, for: c, token: other))
        ink.endRemoval(deleted: false)
        XCTAssertTrue(ink.accept(page, for: a, token: first))
        XCTAssertTrue(ink.accept(page, for: b, token: second))
        try ink.beginRemoval(of: ["乙", "甲"], closingReader: false)
        let late = PageKey(bookID: "乙", index: 1)
        let lateToken = ink.attach(late)
        ink.endRemoval(deleted: true)
        XCTAssertNil(ink.snapshot(a))
        XCTAssertNil(ink.snapshot(b))
        XCTAssertNotNil(ink.snapshot(c))
        let next = InkPage(revision: 2, geometry: page.geometry, drawingData: page.drawingData)
        XCTAssertFalse(ink.accept(next, for: a, token: first))
        XCTAssertFalse(ink.accept(next, for: b, token: second))
        XCTAssertFalse(ink.accept(next, for: late, token: lateToken))
        XCTAssertTrue(ink.accept(next, for: c, token: other))
    }

    func testAnyLastStrokeBlocksItsBatchButNotUnrelatedRemoval() throws {
        let ink = InkSession()
        let page = PageKey(bookID: "乙", index: 0)
        let token = ink.attach(page)
        ink.notePencil(page, token: token, awaiting: true)
        for ids: Set<String> in [["甲", "乙"], ["乙", "丙"]] {
            do { try ink.beginRemoval(of: ids, closingReader: false); XCTFail("仍有笔迹时不能删整批") }
            catch LibraryEditError.pendingInk { }
        }
        try ink.beginRemoval(of: ["甲", "丙"], closingReader: false)
        ink.endRemoval(deleted: true)
        do { try ink.beginRemoval(of: ["甲", "丙"], closingReader: true); XCTFail("关闭阅读器须等待其他书末笔") }
        catch LibraryEditError.pendingInk { }
        ink.notePencil(page, token: token, awaiting: false)
        try ink.beginRemoval(of: ["甲", "乙"], closingReader: true)
        ink.endRemoval(deleted: true)
    }

    func testPendingRecordBlocksOnlyBatchesContainingItsBook() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("未写入", pages: 4))
        let store = ReaderStore(root: root, write: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        var record = ReaderRecord()
        record.revision = 1
        do { _ = try await store.saveRecord(record, for: book.id); XCTFail("存档应进入重试队列") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        let affected = try await store.hasPending(for: ["其他", book.id])
        let unrelated = try await store.hasPending(for: ["其他", String(book.id.prefix(6))])
        XCTAssertTrue(affected)
        XCTAssertFalse(unrelated)
    }

    func testRejectedSnapshotsBlockOnlyTheirBookUntilReplacedByValidData() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("存档不合法", pages: 2))
        let other = try await library.importPDF(from: sample("已保存", pages: 3))
        let store = ReaderStore(root: root)
        var invalid = ReaderRecord()
        invalid.version = 2
        do { _ = try await store.saveRecord(invalid, for: book.id); XCTFail("无效记录不能写盘") }
        catch LibraryError.damaged { }
        let key = PageKey(bookID: book.id, index: 0)
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 100, height: 100), rotation: 0)
        let badInk = InkPage(revision: .max, geometry: geometry, drawingData: PKDrawing().dataRepresentation())
        do { _ = try await store.saveInk(badInk, for: key); XCTFail("无效笔迹不能写盘") }
        catch LibraryError.damaged { }
        try await store.retryPending()
        let affected = try await store.hasPending(for: [other.id, book.id])
        let unrelated = try await store.hasPending(for: other.id)
        XCTAssertTrue(affected)
        XCTAssertFalse(unrelated)
        _ = try await store.saveRecord(ReaderRecord(), for: book.id)
        let inkOutstanding = try await store.hasPending(for: book.id)
        XCTAssertTrue(inkOutstanding)
        _ = try await store.saveInk(.init(revision: 1, geometry: geometry, drawingData: badInk.drawingData), for: key)
        let outstanding = await store.hasPending
        XCTAssertFalse(outstanding)
    }

    func testDifferentContentAtRetriedRevisionCannotClearDeletionProtection() async throws {
        try await checkRepeatedRevision(changeContent: true)
    }

    func testIdenticalContentAtRetriedRevisionClearsDeletionProtection() async throws {
        try await checkRepeatedRevision(changeContent: false)
    }

    private func checkRepeatedRevision(changeContent: Bool) async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("存储空间不足", pages: 3))
        let full = folder.appending(path: "full")
        try Data().write(to: full)
        let store = ReaderStore(root: root) { bytes, file in
            if FileManager.default.fileExists(atPath: full.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(bytes, to: file)
        }
        var record = ReaderRecord()
        record.revision = 2
        record.color = .blue
        do { _ = try await store.saveRecord(record, for: book.id); XCTFail("应当保留待写入版本") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        try FileManager.default.removeItem(at: full)
        if changeContent { record.color = .red }
        let accepted = try await store.saveRecord(record, for: book.id)
        XCTAssertEqual(accepted, !changeContent)
        let before = try await store.loadRecord(book.id)
        XCTAssertEqual(before?.color, .blue)
        let blocked = try await store.hasPending(for: book.id)
        XCTAssertEqual(blocked, changeContent, "原快照写入成功不代表同版本的另一份改动也已保存")
    }

    func testVersionConflictBlocksOnlyDeletionBatchesContainingThatBook() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("冲突书", pages: 4))
        let other = try await library.importPDF(from: sample("其他书", pages: 2))
        let bytes = try writeRecord(for: book, pageIndex: 1)
        let store = ReaderStore(root: root)
        var stale = ReaderRecord()
        stale.revision = 2
        let saved = try await store.saveRecord(stale, for: book.id)
        XCTAssertFalse(saved)
        do {
            try await store.retryPending()
            XCTFail("版本冲突不能报告重试成功")
        } catch is ReaderStore.VersionConflict { }
        let single = try await store.hasPending(for: book.id)
        let batch = try await store.hasPending(for: [other.id, book.id])
        let unrelated = try await store.hasPending(for: [other.id, String(book.id.prefix(6))])
        XCTAssertTrue(single)
        XCTAssertTrue(batch)
        XCTAssertFalse(unrelated)
        stale.revision = 8
        do {
            try await store.commitPreview(stale, for: book.id)
            XCTFail("不能借附件保存覆盖冲突版本")
        } catch LibraryError.damaged { }
        XCTAssertEqual(try Data(contentsOf: recordURL(book)), bytes)
    }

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
