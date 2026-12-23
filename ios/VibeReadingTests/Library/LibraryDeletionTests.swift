import XCTest
@testable import VibeReading

final class LibraryDeletionTests: LibraryTestCase {
    private let fm = FileManager.default

    func testRepeatedPurgeFailureDoesNotReportSecondBookAsDeleted() async throws {
        let library = BookLibrary(root: root)
        let kept = try await library.importPDF(from: sample("保留", pages: 2))
        _ = try await library.importPDF(from: sample("清理中", pages: 3))
        let shelf = try await library.shelf()
        let blocked: @Sendable (URL) throws -> Void = { _ in throw CocoaError(.fileWriteNoPermission) }
        let result = try await library.delete(shelf[0], purge: blocked)
        XCTAssertTrue(result.cleanupPending)
        let before = try Data(contentsOf: marker)
        do {
            _ = try await library.delete(shelf[1], purge: blocked)
            XCTFail("上次清理受阻时不能移除另一本书")
        } catch let error as LibraryEditError {
            XCTAssertTrue(error.localizedDescription.contains("本书尚未删除"))
            XCTAssertFalse(error.localizedDescription.contains("书目已移除"))
        }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertTrue(fm.fileExists(atPath: kept.url.path))
        let after = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(after, [shelf[1]])
    }

    func testCommittedDeletionIsNotUndoneByLostCatalogBeforeCleanupRetry() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("不应恢复", pages: 4))
        _ = try addNotes(to: a)
        let items = try await library.shelf()
        let deleted = try await library.delete(items[0], purge: { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertTrue(deleted.cleanupPending)
        try fm.removeItem(at: marker)
        let restarted = BookLibrary(root: root)
        let recovered = try await restarted.shelf()
        XCTAssertTrue(recovered.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: a.url.deletingLastPathComponent().path))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.appending(path: ".deleting").path).isEmpty)
    }

    func testMissingCopyAndDamagedPointerAllowRemovingOnlyRequestedEntry() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("旧书", pages: 3))
        let b = try await library.importPDF(from: sample("残留", pages: 5))
        _ = try addNotes(to: b)
        try fm.removeItem(at: b.url)
        let items = try await library.shelf()
        let after = try await library.delete(items[0])
        XCTAssertEqual(after.books.map(\.id), [a.id])
        XCTAssertFalse(fm.fileExists(atPath: b.url.deletingLastPathComponent().path))
        let c = try await library.importPDF(from: sample("另一本", pages: 4))
        try Data("broken".utf8).write(to: marker)
        let recovered = try await library.shelf()
        let selected = try XCTUnwrap(recovered.first { $0.id == a.id })
        let final = try await library.delete(selected)
        XCTAssertEqual(final.books.map(\.id), [c.id])
        let current = try await BookLibrary(root: root).current()
        XCTAssertNil(current)
        XCTAssertTrue(fm.fileExists(atPath: c.url.path))
    }

    func testInterruptedBeforeIndexCommitRestoresDirectoryBeforeAutoResume() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("在读", pages: 4))
        let notes = try addNotes(to: a)
        let before = try Data(contentsOf: marker)
        let parent = root.appending(path: ".deleting")
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let moved = parent.appending(path: "\(UUID().uuidString).\(a.id)")
        try fm.moveItem(at: a.url.deletingLastPathComponent(), to: moved)
        let recovered = try await BookLibrary(root: root).current()
        XCTAssertEqual(recovered?.id, a.id)
        XCTAssertFalse(fm.fileExists(atPath: moved.path))
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertEqual(try Data(contentsOf: recordURL(a)), notes["reader.json"])
    }

    func testCleanupFailureAfterCommitResumesWithoutResurrectingBook() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("待删除", pages: 3))
        _ = try addNotes(to: a)
        let items = try await library.shelf()
        let after = try await library.delete(items[0], purge: { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertTrue(after.books.isEmpty)
        XCTAssertTrue(after.cleanupPending)
        let parent = root.appending(path: ".deleting")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: parent.path).count, 1)
        let restart = BookLibrary(root: root)
        let visible = try await restart.shelf()
        XCTAssertTrue(visible.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: a.url.path))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: parent.path).isEmpty)
    }

    func testLinkedFolderAndLinkedStagingDirectoryAreNeverFollowed() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 4))
        let items = try await library.shelf()
        let before = try Data(contentsOf: marker)
        let original = try Data(contentsOf: a.url)
        let dir = a.url.deletingLastPathComponent()
        let outside = folder.appending(path: "书库外")
        try fm.moveItem(at: dir, to: outside)
        try fm.createSymbolicLink(at: dir, withDestinationURL: outside)
        do { _ = try await library.delete(items[0]); XCTFail("不允许删除指向库外的目录") } catch { }
        XCTAssertEqual(try Data(contentsOf: outside.appending(path: "source.pdf")), original)
        try fm.removeItem(at: dir)
        try fm.moveItem(at: outside, to: dir)
        let scratch = folder.appending(path: "不要触碰")
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appending(path: ".deleting"), withDestinationURL: scratch)
        do { _ = try await library.delete(items[0]); XCTFail("不允许通过临时目录链接移走书籍") } catch { }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertEqual(try Data(contentsOf: a.url), original)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    private func addNotes(to book: Book) throws -> [String: Data] {
        let dir = book.url.deletingLastPathComponent()
        try fm.createDirectory(at: dir.appending(path: "ink"), withIntermediateDirectories: true)
        let files = ["reader.json": try writeRecord(for: book, pageIndex: 1),
                     "ink/1.plist": Data("笔迹 \(book.id)".utf8)]
        for (name, bytes) in files { try bytes.write(to: dir.appending(path: name)) }
        return files
    }

    func testDeleteRemovesOnlyConfirmedBookAndReimportStartsClean() async throws {
        let library = BookLibrary(root: root)
        let source = try sample("读本", pages: 6)
        let original = try Data(contentsOf: source)
        let a = try await library.importPDF(from: source)
        _ = try addNotes(to: a)
        var draft = ChapterDraft(book: a)
        try draft.apply(.split(title: "订正", firstPage: 3), at: 0)
        _ = try await library.saveChapters(draft, for: a)
        let b = try await library.importPDF(from: sample("另一册", pages: 4))
        let protected = try addNotes(to: b)
        let otherPDF = try Data(contentsOf: b.url)
        let before = try await library.shelf()
        let sameName = try await library.rename(before[1], to: b.title)
        let result = try await library.delete(sameName[1])
        XCTAssertFalse(result.cleanupPending)
        XCTAssertEqual(result.books, [sameName[0]])
        XCTAssertFalse(fm.fileExists(atPath: a.url.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try Data(contentsOf: b.url), otherPDF)
        for (name, bytes) in protected {
            XCTAssertEqual(try Data(contentsOf: b.url.deletingLastPathComponent().appending(path: name)), bytes)
        }
        let restarted = BookLibrary(root: root)
        let current = try await restarted.current()
        XCTAssertEqual(current?.id, b.id)
        let shelf = try await restarted.shelf()
        XCTAssertEqual(shelf, result.books)
        let fresh = try await restarted.importPDF(from: source)
        XCTAssertEqual(fresh.id, a.id)
        XCTAssertEqual(fresh.title, "读本")
        XCTAssertNil(fresh.chapterRevision)
        let dir = fresh.url.deletingLastPathComponent()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), ["source.pdf"])
        let latest = try await restarted.shelf()
        let progress = await restarted.progress(for: latest[0])
        XCTAssertEqual(progress, .page(1))
    }

    func testDeleteActiveThenLastBookKeepsNoCurrentAndNeverReopensAnotherBook() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 4))
        let b = try await library.importPDF(from: sample("乙", pages: 7))
        let c = try await library.importPDF(from: sample("丙", pages: 5))
        let all = try await library.shelf()
        let result = try await library.delete(all[0])
        XCTAssertEqual(result.books.map(\.id), [b.id, a.id])
        XCTAssertFalse(fm.fileExists(atPath: c.url.path))
        let restart = BookLibrary(root: root)
        let none = try await restart.current()
        XCTAssertNil(none)
        let renamed = try await restart.rename(result.books[1], to: "保留")
        let active = try await restart.current()
        XCTAssertNil(active)
        _ = try await restart.delete(renamed[0])
        let final = try await restart.delete(renamed[1])
        XCTAssertTrue(final.books.isEmpty)
        let blank = BookLibrary(root: root)
        let empty = try await blank.shelf()
        let pointer = try await blank.current()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertNil(pointer)
        XCTAssertFalse(String(decoding: try Data(contentsOf: marker), as: UTF8.self).contains(a.id))
    }

    func testDeletionRejectsStaleSelectionEvenAfterSameFileReimport() async throws {
        let library = BookLibrary(root: root)
        let source = try sample("书", pages: 4)
        let a = try await library.importPDF(from: source)
        let all = try await library.shelf()
        let named = try await library.rename(all[0], to: "已改名")
        do { _ = try await library.delete(all[0]); XCTFail("旧书名不应通过确认") }
        catch LibraryEditError.stale { }
        _ = try await library.delete(named[0])
        do { _ = try await library.delete(named[0]); XCTFail("重复删除") }
        catch LibraryEditError.stale { }
        _ = try await library.importPDF(from: source)
        let before = try Data(contentsOf: marker)
        do { _ = try await library.delete(all[0]); XCTFail("重新导入的书需要重新确认") }
        catch LibraryEditError.stale { }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertTrue(fm.fileExists(atPath: a.url.path))
    }

    func testCancelledOrFailedIndexWriteRestoresPDFAndRecords() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("正在读", pages: 4))
        let notes = try addNotes(to: a)
        let before = try Data(contentsOf: marker)
        let bytes = try Data(contentsOf: a.url)
        let items = try await library.shelf()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.delete(items[0])
        }
        do { _ = try await task.value; XCTFail("取消时不应删除") } catch is CancellationError { }
        let failed = BookLibrary(root: root, writeCurrent: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do { _ = try await failed.delete(items[0]); XCTFail("写满应回滚") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertEqual(try Data(contentsOf: a.url), bytes)
        for (name, data) in notes {
            XCTAssertEqual(try Data(contentsOf: a.url.deletingLastPathComponent().appending(path: name)), data)
        }
        let reopened = try await BookLibrary(root: root).current()
        XCTAssertEqual(reopened?.id, a.id)
    }
}
