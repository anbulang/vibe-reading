import XCTest
@testable import VibeReading

final class LibraryPinningTests: LibraryTestCase {
    func testLegacyDirectoryDatesAreReadWithoutWritingAndSurviveFirstOpen() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("旧书", pages: 6))
        let notes = try writeRecord(for: a, pageIndex: 2)
        let b = try await library.importPDF(from: sample("我的书", pages: 2))
        let legacy = try JSONSerialization.data(withJSONObject: ["id": b.id, "title": "保留的名称"])
        try legacy.write(to: marker)
        let folder = a.url.deletingLastPathComponent()
        let attrs = try FileManager.default.attributesOfItem(atPath: folder.path)
        let created = try XCTUnwrap(attrs[.creationDate] as? Date)
        let old = try await library.shelf()
        XCTAssertEqual(old.map(\.id), [b.id, a.id])
        XCTAssertEqual(old[0].title, "保留的名称")
        XCTAssertNotNil(old[0].importedAt)
        XCTAssertEqual(old[1].importedAt, created)
        XCTAssertFalse(old.contains(where: \.isPinned))
        XCTAssertEqual(try Data(contentsOf: marker), legacy)
        _ = try await library.open(id: a.id)
        let upgraded = try await library.shelf()
        XCTAssertEqual(upgraded[0].importedAt, created)
        XCTAssertEqual(upgraded[1].importedAt, old[0].importedAt)
        XCTAssertEqual(try Data(contentsOf: recordURL(a)), notes)
    }

    func testMalformedPinAndDateCannotEraseGroupsCurrentOrOtherBookMetadata() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("春", pages: 5))
        let b = try await library.importPDF(from: sample("秋", pages: 3))
        let before = try await library.catalog()
        let group = LibraryGroup(name: "季节")
        let grouped = try await library.updateGroups(.membership(b.id, [group.id], adding: [group]), from: before)
        let pinned = try await library.setPinned(true, for: grouped.books[1])
        let data = try editIndex { rows in
            rows[0]["isPinned"] = ["损坏"]
            rows[0]["importedAt"] = "unknown"
        }
        let fresh = BookLibrary(root: root)
        let restored = try await fresh.catalog()
        XCTAssertEqual(restored.books.map(\.id), [b.id, a.id])
        XCTAssertFalse(restored.books[0].isPinned)
        XCTAssertNotNil(restored.books[0].importedAt)
        XCTAssertEqual(restored.books[1], pinned[1])
        XCTAssertEqual(restored.groups, grouped.groups)
        let current = try await fresh.current()
        XCTAssertEqual(current?.id, b.id)
        XCTAssertEqual(try Data(contentsOf: marker), data)
    }

    func testUnknownLegacyImportTimeDoesNotFollowBookDirectoryLinksOrMissingFolders() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("借来的时间", pages: 3))
        let data = try editIndex { rows in
            rows[0]["importedAt"] = nil
            rows[0]["isPinned"] = nil
        }
        let directory = book.url.deletingLastPathComponent()
        let elsewhere = folder.appending(path: "存放原件")
        try FileManager.default.moveItem(at: directory, to: elsewhere)
        let absent = try await library.shelf()
        XCTAssertNil(absent[0].importedAt)
        try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: elsewhere)
        let linked = try await library.shelf()
        XCTAssertNil(linked[0].importedAt)
        XCTAssertFalse(linked[0].isPinned)
        XCTAssertEqual(try Data(contentsOf: marker), data)
    }

    private func editIndex(_ edit: (inout [[String: Any]]) -> Void) throws -> Data {
        var top = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        var books = try XCTUnwrap(top["recent"] as? [[String: Any]])
        edit(&books)
        top["recent"] = books
        let data = try JSONSerialization.data(withJSONObject: top)
        try data.write(to: marker, options: .atomic)
        return data
    }

    func testPinSurvivesRenameReopenAndReimportWithoutChangingFirstImport() async throws {
        let library = BookLibrary(root: root)
        let input = try sample("课本", pages: 9)
        let a = try await library.importPDF(from: input)
        let notes = try writeRecord(for: a, pageIndex: 6)
        let b = try await library.importPDF(from: sample("正在读", pages: 5))
        let initial = try await library.catalog()
        let firstDate = try XCTUnwrap(initial.books[1].importedAt)
        let group = LibraryGroup(name: "常用")
        let grouped = try await library.updateGroups(.membership(a.id, [group.id], adding: [group]), from: initial)
        let pinned = try await library.setPinned(true, for: grouped.books[1])
        XCTAssertEqual(pinned.map(\.id), [b.id, a.id])
        XCTAssertEqual(pinned.map(\.isPinned), [false, true])
        let current = try await library.current()
        XCTAssertEqual(current?.id, b.id)
        _ = try await library.rename(pinned[1], to: "学习笔记")
        let fresh = BookLibrary(root: root)
        let restored = try await fresh.catalog()
        XCTAssertEqual(restored.books.map(\.isPinned), [false, true])
        XCTAssertEqual(restored.books[1].importedAt, firstDate)
        _ = try await fresh.open(id: a.id)
        let opened = try await fresh.shelf()
        XCTAssertEqual(opened.map(\.id), [a.id, b.id])
        XCTAssertTrue(opened[0].isPinned)
        XCTAssertEqual(opened[0].importedAt, firstDate)
        let copy = folder.appending(path: "不同的文件名.pdf")
        try FileManager.default.copyItem(at: input, to: copy)
        _ = try await fresh.importPDF(from: copy)
        let after = try await BookLibrary(root: root).catalog()
        XCTAssertEqual(after.books, opened)
        XCTAssertEqual(after.books[0].title, "学习笔记")
        XCTAssertEqual(after.groups, grouped.groups)
        let progress = await fresh.progress(for: after.books[0])
        XCTAssertEqual(progress, .page(7))
        XCTAssertEqual(try Data(contentsOf: recordURL(a)), notes)
        XCTAssertEqual(try Data(contentsOf: a.url), try Data(contentsOf: input))
    }

    func testImportRecordsLocalTimeNotSourceAgeAndRepairRetainsIt() async throws {
        let library = BookLibrary(root: root)
        let file = try sample("很早的原件", pages: 4)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 500)], ofItemAtPath: file.path)
        let start = Date()
        let a = try await library.importPDF(from: file)
        let end = Date()
        let saved = try await library.shelf()
        let first = try XCTUnwrap(saved[0].importedAt)
        XCTAssertTrue((start...end).contains(first))
        _ = try await library.setPinned(true, for: saved[0])
        try FileManager.default.removeItem(at: a.url)
        let missing = try await library.shelf()
        XCTAssertTrue(missing[0].isPinned)
        XCTAssertEqual(missing[0].importedAt, first)
        _ = try await library.importPDF(from: file)
        let repaired = try await library.shelf()
        XCTAssertTrue(repaired[0].isPinned)
        XCTAssertEqual(repaired[0].importedAt, first)
        XCTAssertEqual(repaired[0].entryID, saved[0].entryID)
    }

    func testMultiplePinsAndUnpinNeverRewriteRecencyOrSelectACurrentBook() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("同名", pages: 2))
        let b = try await library.importPDF(from: sample("同名", pages: 3))
        _ = try await library.importPDF(from: sample("移除当前书", pages: 4))
        let shelf = try await library.shelf()
        let remaining = try await library.delete(shelf[0]).books
        let first = try await library.setPinned(true, for: remaining[1])
        let second = try await library.setPinned(true, for: first[0])
        XCTAssertTrue(second.allSatisfy(\.isPinned))
        let unpinned = try await library.setPinned(false, for: second[1])
        XCTAssertEqual(unpinned.map(\.id), [b.id, a.id])
        XCTAssertEqual(unpinned.map(\.isPinned), [true, false])
        let restarted = BookLibrary(root: root)
        let current = try await restarted.current()
        let persisted = try await restarted.shelf()
        XCTAssertNil(current)
        XCTAssertEqual(persisted, unpinned)
    }

    func testDeleteAndFreshImportCannotRestoreOrAcceptTheOldPin() async throws {
        let library = BookLibrary(root: root)
        let input = try sample("重来", pages: 3)
        _ = try await library.importPDF(from: input)
        let prior = Date(timeIntervalSince1970: 946684800)
        _ = try editIndex { $0[0]["importedAt"] = prior.timeIntervalSinceReferenceDate }
        let original = try await library.shelf()
        XCTAssertEqual(original[0].importedAt, prior)
        let pinned = try await library.setPinned(true, for: original[0])
        _ = try await library.delete(pinned[0])
        _ = try await library.importPDF(from: input)
        let after = try await library.shelf()
        XCTAssertFalse(after[0].isPinned)
        XCTAssertGreaterThan(try XCTUnwrap(after[0].importedAt), prior)
        XCTAssertNotEqual(after[0].entryID, original[0].entryID)
        let bytes = try Data(contentsOf: marker)
        do {
            _ = try await library.setPinned(true, for: original[0])
            XCTFail("旧菜单不能修改重导后的新记录")
        } catch LibraryEditError.stale { }
        XCTAssertEqual(try Data(contentsOf: marker), bytes)
    }

    func testWriteFailureCancellationAndStalePinLeaveCurrentIndexIntact() async throws {
        let library = BookLibrary(root: root)
        _ = try await library.importPDF(from: sample("要置顶的书", pages: 4))
        let initial = try await library.shelf()
        let bytes = try Data(contentsOf: marker)
        let full = BookLibrary(root: root, writeCurrent: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do {
            _ = try await full.setPinned(true, for: initial[0])
            XCTFail("应报告置顶失败")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.setPinned(true, for: initial[0])
        }
        do { _ = try await cancelled.value; XCTFail("取消后不能写置顶") }
        catch is CancellationError { }
        XCTAssertEqual(try Data(contentsOf: marker), bytes)
        let renamed = try await library.rename(initial[0], to: "新书名")
        do {
            _ = try await library.setPinned(true, for: initial[0])
            XCTFail("不能覆盖新的书名")
        } catch LibraryEditError.stale { }
        let latest = try await library.shelf()
        XCTAssertEqual(latest, renamed)
    }
}
