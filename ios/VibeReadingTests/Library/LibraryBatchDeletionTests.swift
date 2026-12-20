import XCTest
@testable import VibeReading

final class LibraryBatchDeletionTests: LibraryTestCase {
    private let fm = FileManager.default

    private var staging: URL { root.appending(path: ".deleting", directoryHint: .isDirectory) }

    func testBatchRemovesOnlyConfirmedBooksAndKeepsCurrentAndEmptyGroups() async throws {
        let library = BookLibrary(root: root)
        let first = try sample("读本", pages: 4)
        let original = try Data(contentsOf: first)
        let a = try await library.importPDF(from: first)
        _ = try writeRecord(for: a, pageIndex: 1)
        var draft = ChapterDraft(book: a)
        try draft.apply(.split(title: "手动分章", firstPage: 2), at: 0)
        _ = try await library.saveChapters(draft, for: a)
        let b = try await library.importPDF(from: sample("乙", pages: 5))
        let ink = b.url.deletingLastPathComponent().appending(path: "ink")
        try fm.createDirectory(at: ink, withIntermediateDirectories: false)
        try Data("原笔迹".utf8).write(to: ink.appending(path: "1.plist"))
        let c = try await library.importPDF(from: sample("保留", pages: 3))
        let notes = try writeRecord(for: c, pageIndex: 1)
        let copy = try Data(contentsOf: c.url)
        let books = try await library.shelf()
        let renamed = try await library.rename(books[0], to: "读本")
        _ = try await library.setPinned(true, for: renamed[0])
        let catalog = try await library.catalog()
        let both = LibraryGroup(name: "共用")
        let empty = LibraryGroup(name: "归档")
        let grouped = try await library.updateGroups(.membership(a.id, [both.id, empty.id], adding: [both, empty]),
                                                     from: catalog)
        let saved = try await library.updateGroups(.books(both.id, [a.id, b.id, c.id]), from: grouped)
        let kept = saved.books[0]
        let result = try await library.delete([saved.books[2], saved.books[1]])
        XCTAssertFalse(result.cleanupPending)
        XCTAssertEqual(result.books, [kept])
        XCTAssertFalse(fm.fileExists(atPath: a.url.deletingLastPathComponent().path))
        XCTAssertFalse(fm.fileExists(atPath: b.url.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: first), original)
        XCTAssertEqual(try Data(contentsOf: c.url), copy)
        XCTAssertEqual(try Data(contentsOf: recordURL(c)), notes)
        let restart = BookLibrary(root: root)
        let restored = try await restart.catalog()
        XCTAssertEqual(restored.books, [kept])
        XCTAssertEqual(restored.groups.map(\.bookIDs), [[c.id], []])
        let current = try await restart.current()
        XCTAssertEqual(current?.id, c.id)
        let fresh = try await restart.importPDF(from: first)
        XCTAssertNil(fresh.chapterRevision)
        let after = try await restart.catalog()
        XCTAssertTrue(after.groups(for: a.id).isEmpty)
        XCTAssertNotEqual(after.books[0].entryID, saved.books[2].entryID)
        XCTAssertFalse(fm.fileExists(atPath: recordURL(a).path))
    }

    func testBatchRemovesCurrentAndMissingDirectoryWithoutSelectingASurvivor() async throws {
        let library = BookLibrary(root: root)
        let kept = try await library.importPDF(from: sample("保留", pages: 3))
        let missing = try await library.importPDF(from: sample("丢失", pages: 4))
        _ = try await library.importPDF(from: sample("删除", pages: 5))
        try fm.moveItem(at: missing.url.deletingLastPathComponent(), to: folder.appending(path: "丢失目录"))
        let books = try await library.shelf()
        let result = try await library.delete(Array(books.prefix(2)))
        XCTAssertEqual(result.books.map(\.id), [kept.id])
        let restarted = BookLibrary(root: root)
        let none = try await restarted.current()
        XCTAssertNil(none)
        _ = try await restarted.importPDF(from: sample("再来一册", pages: 6))
        let remaining = try await restarted.shelf()
        let empty = try await restarted.delete(remaining)
        XCTAssertTrue(empty.books.isEmpty)
        let final = try await BookLibrary(root: root).shelf()
        XCTAssertTrue(final.isEmpty)
    }

    func testBatchRejectsEmptyDuplicateAndStaleSelectionEvenAfterReimport() async throws {
        let library = BookLibrary(root: root)
        let file = try sample("旧书", pages: 3)
        let old = try await library.importPDF(from: file)
        let other = try await library.importPDF(from: sample("另一册", pages: 4))
        let before = try await library.shelf()
        _ = try await library.delete(before[1])
        _ = try await library.importPDF(from: file)
        let fresh = try await library.shelf()
        let renamed = try await library.rename(fresh[0], to: "新书名")
        let index = try Data(contentsOf: marker)
        for invalid: [ShelfBook] in [[], [renamed[0], renamed[0]], before, [renamed[1], fresh[0]]] {
            do { _ = try await library.delete(invalid); XCTFail("必须重新选择并确认") }
            catch LibraryEditError.stale { }
            XCTAssertEqual(try Data(contentsOf: marker), index)
            XCTAssertTrue(fm.fileExists(atPath: old.url.path))
            XCTAssertTrue(fm.fileExists(atPath: other.url.path))
        }
    }

    func testBatchRejectsSwappedDirectoriesBeforeMovingAnyBook() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("选中的甲", pages: 3))
        let b = try await library.importPDF(from: sample("未选的乙", pages: 4))
        let c = try await library.importPDF(from: sample("选中的丙", pages: 5))
        let books = try await library.shelf()
        let index = try Data(contentsOf: marker)
        let paths = [a, b, c].map { $0.url.deletingLastPathComponent() }
        for (offset, book) in [a, b, c].enumerated() { try writeRecord(for: book, pageIndex: offset) }
        let temp = folder.appending(path: "交换")
        try fm.moveItem(at: paths[0], to: temp)
        try fm.moveItem(at: paths[1], to: paths[0])
        try fm.moveItem(at: temp, to: paths[1])
        let files = [a, b, c].flatMap { [$0.url, recordURL($0)] }
        let before = try files.map { try Data(contentsOf: $0) }
        do {
            _ = try await library.delete([books[0], books[2]])
            XCTFail("最后一本的目录含未选书，整批都不能移动")
        } catch let error as LibraryEditError {
            XCTAssertTrue(error.localizedDescription.contains(a.title))
            XCTAssertTrue(error.localizedDescription.contains("没有删除"))
        }
        XCTAssertFalse(fm.fileExists(atPath: staging.path))
        XCTAssertEqual(try Data(contentsOf: marker), index)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    func testBatchAcceptsIdenticalReplacementAndUnversionedLegacyCopy() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("旧版", pages: 3))
        let b = try await library.importPDF(from: sample("同一份内容", pages: 4))
        var books = try await library.shelf()
        books[1].sourceVersion = nil
        try await library.saveShelf(books, currentID: b.id)
        try Data(contentsOf: b.url).write(to: b.url, options: .atomic)
        XCTAssertNotEqual(LibrarySourceVersion(b.url), books[0].sourceVersion)
        let result = try await library.delete(books)
        XCTAssertTrue(result.books.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: a.url.path))
        XCTAssertFalse(fm.fileExists(atPath: b.url.path))
    }

    func testBatchCannotFollowALinkEvenOnTheLastBook() async throws {
        let library = BookLibrary(root: root)
        let b = try await library.importPDF(from: sample("链接", pages: 3))
        let a = try await library.importPDF(from: sample("正常", pages: 4))
        let books = try await library.shelf()
        let before = try Data(contentsOf: marker)
        let external = try sample("无关", pages: 1)
        let bytes = try Data(contentsOf: external)
        try fm.createSymbolicLink(at: b.url.deletingLastPathComponent().appending(path: "chapters.json"),
                                  withDestinationURL: external)
        do { _ = try await library.delete(books); XCTFail("任一本路径异常都应拒绝") }
        catch LibraryError.damaged { }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertEqual(try Data(contentsOf: external), bytes)
        XCTAssertTrue(fm.fileExists(atPath: a.url.path))
        XCTAssertTrue(fm.fileExists(atPath: b.url.path))
    }

    func testCancellationAndFailedCommitRestoreEveryFileAndMembership() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 3))
        let b = try await library.importPDF(from: sample("乙", pages: 4))
        let records = try [a, b].map { try writeRecord(for: $0, pageIndex: 1) }
        let copies = try [a, b].map { try Data(contentsOf: $0.url) }
        let catalog = try await library.catalog()
        let group = LibraryGroup(name: "笔记")
        let saved = try await library.updateGroups(.membership(b.id, [group.id], adding: [group]), from: catalog)
        let before = try Data(contentsOf: marker)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.delete(saved.books)
        }
        do { _ = try await task.value; XCTFail("取消不能提交") } catch is CancellationError { }
        let full = BookLibrary(root: root, writeCurrent: { data, _ in
            // 只有整批都准备好才允许尝试写入书单。
            guard !FileManager.default.fileExists(atPath: a.url.path),
                  !FileManager.default.fileExists(atPath: b.url.path),
                  !String(decoding: data, as: UTF8.self).contains(a.id),
                  !String(decoding: data, as: UTF8.self).contains(b.id) else { throw LibraryError.damaged }
            throw CocoaError(.fileWriteOutOfSpace)
        })
        do { _ = try await full.delete(saved.books); XCTFail("写入失败应整批恢复") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertEqual(try [a, b].map { try Data(contentsOf: recordURL($0)) }, records)
        XCTAssertEqual(try [a, b].map { try Data(contentsOf: $0.url) }, copies)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: staging.path).isEmpty)
        let after = try await BookLibrary(root: root).catalog()
        XCTAssertEqual(after, saved)
    }

    func testBatchCleanupRetryCannotReviveBooksOrDeleteNextBatch() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("保留的书", pages: 2))
        let b = try await library.importPDF(from: sample("已删除甲", pages: 3))
        let c = try await library.importPDF(from: sample("已删除乙", pages: 4))
        let books = try await library.shelf()
        let fail: @Sendable (URL) throws -> Void = { _ in throw CocoaError(.fileWriteNoPermission) }
        let result = try await library.delete(Array(books.prefix(2)), purge: fail)
        XCTAssertTrue(result.cleanupPending)
        XCTAssertEqual(result.books.map(\.id), [a.id])
        do { _ = try await library.delete(result.books, purge: fail); XCTFail("上批未清理，不可覆盖提交标识") }
        catch LibraryEditError.previousCleanupPending { }
        let entries = try fm.contentsOfDirectory(atPath: staging.path)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual((entries.first as NSString?)?.pathExtension, "committed")
        try fm.moveItem(at: marker, to: folder.appending(path: "丢失书单"))
        let after = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(after.map(\.id), [a.id])
        XCTAssertFalse(fm.fileExists(atPath: b.url.path))
        XCTAssertFalse(fm.fileExists(atPath: c.url.path))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: staging.path).isEmpty)
    }

    private func stage(_ books: [Book], token: UUID = UUID()) throws -> URL {
        let batch = staging.appending(path: "\(token.uuidString).batch", directoryHint: .isDirectory)
        try fm.createDirectory(at: batch, withIntermediateDirectories: true)
        for book in books {
            try fm.moveItem(at: book.url.deletingLastPathComponent(), to: batch.appending(path: book.id))
        }
        return batch
    }

    func testRestartRestoresEveryDirectoryMovedBeforeTheIndexCommit() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 3))
        let notes = try writeRecord(for: a, pageIndex: 1)
        let b = try await library.importPDF(from: sample("乙", pages: 4))
        let c = try await library.importPDF(from: sample("当前", pages: 5))
        let index = try Data(contentsOf: marker)
        let batch = try stage([a, c])
        let fresh = BookLibrary(root: root)
        let current = try await fresh.current()
        XCTAssertEqual(current?.id, c.id)
        let books = try await fresh.shelf()
        XCTAssertEqual(books.map(\.id), [c.id, b.id, a.id])
        XCTAssertEqual(try Data(contentsOf: recordURL(a)), notes)
        XCTAssertEqual(try Data(contentsOf: marker), index)
        XCTAssertFalse(fm.fileExists(atPath: batch.path))
    }

    func testRestartAfterIndexCommitFinishesEntireBatchWithoutRestoringIt() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 3))
        let b = try await library.importPDF(from: sample("乙", pages: 4))
        let c = try await library.importPDF(from: sample("当前", pages: 5))
        let books = try await library.shelf()
        let token = UUID()
        let batch = try stage([a, b], token: token)
        try await library.saveShelf([books[0]], currentID: c.id, removal: token)
        let fresh = BookLibrary(root: root)
        let visible = try await fresh.shelf()
        XCTAssertEqual(visible, [books[0]])
        XCTAssertFalse(fm.fileExists(atPath: batch.path))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: staging.path).isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: a.url.path))
        XCTAssertFalse(fm.fileExists(atPath: b.url.path))
    }

    func testUnrelatedDamagedRowCannotUndoCommittedBatchBeforeCleanup() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("已删除甲", pages: 3))
        let b = try await library.importPDF(from: sample("已删除乙", pages: 4))
        let kept = try await library.importPDF(from: sample("保留", pages: 5))
        let notes = try writeRecord(for: kept, pageIndex: 1)
        let books = try await library.shelf()
        let token = UUID()
        let batch = try stage([a, b], token: token)
        try await library.saveShelf([books[0]], currentID: kept.id, removal: token)
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        var recent = try XCTUnwrap(index["recent"] as? [[String: Any]])
        recent[0]["pageCount"] = "无法读取"
        index["recent"] = recent
        try JSONSerialization.data(withJSONObject: index).write(to: marker, options: .atomic)

        let recovered = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(recovered.map(\.id), [kept.id])
        XCTAssertFalse(fm.fileExists(atPath: batch.path))
        XCTAssertFalse(fm.fileExists(atPath: a.url.path))
        XCTAssertFalse(fm.fileExists(atPath: b.url.path))
        XCTAssertEqual(try Data(contentsOf: recordURL(kept)), notes)
    }

    func testRewritingAnUnreadableIndexPreservesItsRemovalToken() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("已删除甲", pages: 3))
        let b = try await library.importPDF(from: sample("已删除乙", pages: 4))
        let token = UUID()
        _ = try stage([a, b], token: token)
        let damaged: [String: Any] = ["lastRemoval": token.uuidString, "recent": ["坏书目"]]
        try JSONSerialization.data(withJSONObject: damaged).write(to: marker, options: .atomic)
        // 暂存目录尚未能改名，修复书单也不能抹掉已经提交过的删除操作。
        try await library.saveShelf([], currentID: nil)
        let after = try await BookLibrary(root: root).shelf()
        XCTAssertTrue(after.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: a.url.path))
        XCTAssertFalse(fm.fileExists(atPath: b.url.path))
    }

    func testIncompleteRecoveryDoesNotOverwriteAConflictOrStrandOtherBooks() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("有冲突", pages: 3))
        let b = try await library.importPDF(from: sample("仍要还原", pages: 4))
        let notes = try writeRecord(for: a, pageIndex: 1)
        let batch = try stage([a, b])
        let directory = a.url.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let unrelated = directory.appending(path: "无关文件")
        try Data("保留".utf8).write(to: unrelated)
        do { _ = try await library.shelf(); XCTFail("恢复冲突必须提示") }
        catch LibraryEditError.recoveryFailed { }
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("保留".utf8))
        XCTAssertTrue(fm.fileExists(atPath: b.url.path))
        XCTAssertTrue(fm.fileExists(atPath: batch.appending(path: a.id).path))
        try fm.moveItem(at: directory, to: folder.appending(path: "已避开冲突"))
        let restored = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(restored.map(\.id), [b.id, a.id])
        XCTAssertEqual(try Data(contentsOf: recordURL(a)), notes)
        XCTAssertFalse(fm.fileExists(atPath: batch.path))
    }
}
