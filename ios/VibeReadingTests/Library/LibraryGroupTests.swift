import XCTest
@testable import VibeReading

final class LibraryGroupTests: LibraryTestCase {
    func testPastedInvisibleEdgesCannotDisguiseSystemOrExistingGroupNames() throws {
        let catalog = LibraryCatalog(books: [], groups: [LibraryGroup(name: "AI"), LibraryGroup(name: "在读")])
        for name in ["全部\u{200D}", "\u{2060} 未分组", "AI\u{200D}", "\u{FEFF} ａｉ　"] {
            XCTAssertThrowsError(try catalog.applying(.create(name)), "不能在菜单中显示两个同名选项")
            XCTAssertThrowsError(try catalog.applying(.rename(catalog.groups[1].id, to: name)))
        }
        let emoji = "👩‍💻 编程"
        let created = try catalog.applying(.create(emoji))
        XCTAssertEqual(created.groups.last?.name, emoji)
        XCTAssertNoThrow(try created.applying(.create("👩💻 编程")))
    }

    func testOrphanedIDInDamagedGroupCannotAttachOnFreshImport() async throws {
        let library = BookLibrary(root: root)
        let source = try sample("从头再读", pages: 4)
        let removed = try await library.importPDF(from: source)
        let kept = try await library.importPDF(from: sample("保留", pages: 3))
        let initial = try await library.catalog()
        let group = LibraryGroup(name: "项目")
        let grouped = try await library.updateGroups(.membership(kept.id, [group.id], adding: [group]), from: initial)
        _ = try await library.delete(grouped.books[1])
        // 模拟只有一条旧分组关系还在，书目和本机副本均已移除。
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        index["groups"] = [["id": group.id.uuidString, "name": group.name, "bookIDs": [removed.id, kept.id]]]
        try JSONSerialization.data(withJSONObject: index).write(to: marker, options: .atomic)
        let restart = BookLibrary(root: root)
        let before = try await restart.catalog()
        XCTAssertEqual(before.groups.first?.bookIDs, [kept.id])
        _ = try await restart.importPDF(from: source)
        let after = try await BookLibrary(root: root).catalog()
        XCTAssertEqual(after.groups, before.groups)
        XCTAssertEqual(after.visible(in: .ungrouped).map(\.id), [removed.id])
        XCTAssertEqual(after.visible(in: .group(group.id)).map(\.id), [kept.id])
    }

    func testUncheckingDraftGroupBeforeSavingDoesNotLeaveAnEmptyGroup() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("选读", pages: 3))
        let original = try await library.catalog()
        let first = LibraryGroup(name: "学习")
        let removed = LibraryGroup(name: "误选")
        let edited = try await library.updateGroups(
            .membership(book.id, [first.id], adding: [first, removed]), from: original
        )
        XCTAssertEqual(edited.groups.map(\.id), [first.id])
        let cleared = try await library.updateGroups(.membership(book.id, []), from: edited)
        XCTAssertEqual(cleared.groups, [first])
        let restarted = try await BookLibrary(root: root).catalog()
        XCTAssertEqual(restarted, cleared)
        XCTAssertEqual(restarted.visible(in: .ungrouped).map(\.id), [book.id])
    }

    func testMalformedGroupDoesNotHideValidBooksTitlesOrOtherGroups() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("旧文件名", pages: 4))
        let initial = try await library.shelf()
        _ = try await library.rename(initial[0], to: "手动书名")
        let id = UUID()
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        data["groups"] = [
            ["id": "invalid"],
            ["id": id.uuidString, "name": "保留", "bookIDs": [book.id, "missing"]],
            ["id": id.uuidString, "name": "重复标识", "bookIDs": []],
            ["id": UUID().uuidString, "name": "　保留 ", "bookIDs": []],
            ["id": UUID().uuidString, "name": "未分组", "bookIDs": []]
        ]
        try JSONSerialization.data(withJSONObject: data).write(to: marker)
        let restart = BookLibrary(root: root)
        let restored = try await restart.current()
        XCTAssertEqual(restored?.title, "手动书名")
        let catalog = try await restart.catalog()
        XCTAssertEqual(catalog.groups.map(\.name), ["保留"])
        XCTAssertEqual(catalog.groups.first?.bookIDs, [book.id])
        XCTAssertEqual(catalog.visible(in: .group(id)).map(\.id), [book.id])
    }

    func testOldCatalogMigrationKeepsCurrentAndGroupsAcrossRenameOpenAndReimport() async throws {
        let library = BookLibrary(root: root)
        let source = try sample("旧书", pages: 3, title: "旧书题名")
        let old = try await library.importPDF(from: source)
        let bytes = try writeRecord(for: old, pageIndex: 1)
        let active = try await library.importPDF(from: sample("当前", pages: 5))
        let legacy = try JSONSerialization.data(withJSONObject: ["id": active.id, "title": active.title])
        try legacy.write(to: marker)
        let recovered = try await library.catalog()
        XCTAssertTrue(recovered.groups.isEmpty)
        XCTAssertEqual(recovered.visible(in: .ungrouped).map(\.id), [active.id, old.id])
        XCTAssertEqual(try Data(contentsOf: marker), legacy)
        let made = try await library.updateGroups(.create("学习"), from: recovered)
        let id = try XCTUnwrap(made.groups.first?.id)
        let grouped = try await library.updateGroups(.books(id, [old.id]), from: made)
        _ = try await library.rename(grouped.books[1], to: "我的书名")
        let named = try await library.catalog()
        XCTAssertEqual(named.groups, grouped.groups)
        _ = try await library.open(id: old.id)
        let switched = try await library.catalog()
        XCTAssertEqual(switched.groups, grouped.groups)
        _ = try await library.open(id: active.id)
        let copy = folder.appending(path: "另一个名字.pdf")
        try FileManager.default.copyItem(at: source, to: copy)
        _ = try await library.importPDF(from: copy)
        let after = try await BookLibrary(root: root).catalog()
        XCTAssertEqual(after.visible(in: .group(id)).map(\.title), ["我的书名"])
        XCTAssertEqual(after.visible(in: .ungrouped).map(\.id), [active.id])
        XCTAssertEqual(after.books.map(\.id), [old.id, active.id])
        XCTAssertEqual(try Data(contentsOf: recordURL(old)), bytes)
    }

    func testDeleteAndReimportClearMembershipAndRefuseOldBookDraft() async throws {
        let library = BookLibrary(root: root)
        let source = try sample("重导", pages: 4)
        let old = try await library.importPDF(from: source)
        let initial = try await library.catalog()
        let made = try await library.updateGroups(.create("在读"), from: initial)
        let id = try XCTUnwrap(made.groups.first?.id)
        let grouped = try await library.updateGroups(.books(id, [old.id]), from: made)
        let outcome = try await library.delete(grouped.books[0], purge: { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertTrue(outcome.cleanupPending)
        XCTAssertFalse(String(decoding: try Data(contentsOf: marker), as: UTF8.self).contains(old.id))
        let restart = BookLibrary(root: root)
        _ = try await restart.importPDF(from: source)
        let latest = try await restart.catalog()
        XCTAssertEqual(latest.groups, made.groups)
        XCTAssertTrue(latest.visible(in: .group(id)).isEmpty)
        XCTAssertEqual(latest.visible(in: .ungrouped).map(\.id), [old.id])
        do { _ = try await restart.updateGroups(.membership(old.id, [id]), from: made); XCTFail("不能沿用删除前的选择") }
        catch LibraryGroupError.stale { }
    }

    func testMissingCopyAndAbsentFolderCanBeOrganizedThenRemovedWithoutLeavingMembership() async throws {
        let library = BookLibrary(root: root)
        let missing = try await library.importPDF(from: sample("无副本", pages: 3))
        let keep = try await library.importPDF(from: sample("另一本", pages: 4))
        let original = try await library.catalog()
        try FileManager.default.removeItem(at: missing.url)
        let named = try await library.updateGroups(.create("本地书"), from: original)
        let id = try XCTUnwrap(named.groups.first?.id)
        let grouped = try await library.updateGroups(.books(id, [missing.id, keep.id]), from: named)
        XCTAssertEqual(grouped.visible(in: .group(id)).map(\.id), [keep.id, missing.id])
        try FileManager.default.removeItem(at: missing.url.deletingLastPathComponent())
        _ = try await library.delete(grouped.books[1])
        let after = try await library.catalog()
        XCTAssertEqual(after.groups.first?.bookIDs, [keep.id])
        XCTAssertEqual(after.books.map(\.id), [keep.id])
    }

    func testDeletionRollbackCancellationAndDiskFullLeaveMembershipAndIndexUntouched() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("当前", pages: 2))
        let catalog = try await library.catalog()
        let group = LibraryGroup(name: "待读")
        let saved = try await library.updateGroups(.membership(book.id, [group.id], adding: [group]), from: catalog)
        let before = try Data(contentsOf: marker)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.updateGroups(.delete(group.id), from: saved)
        }
        do { _ = try await cancelled.value; XCTFail("取消不应写入") } catch is CancellationError { }
        let full = BookLibrary(root: root, writeCurrent: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        for edit in [LibraryGroupEdit.rename(group.id, to: "改名"), .membership(book.id, []), .delete(group.id)] {
            do { _ = try await full.updateGroups(edit, from: saved); XCTFail("写入错误应可见") }
            catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
            XCTAssertEqual(try Data(contentsOf: marker), before)
        }
        do { _ = try await full.delete(saved.books[0]); XCTFail("整书删除应回滚") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        let restored = try await library.catalog()
        XCTAssertEqual(restored, saved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.url.path))
        XCTAssertEqual(try Data(contentsOf: marker), before)
    }

    func testGroupUpdatesNeverFollowLinkedIndexOrRoot() async throws {
        let fm = FileManager.default
        let library = BookLibrary(root: root)
        _ = try await library.importPDF(from: sample("保护", pages: 2))
        let original = try await library.catalog()
        let content = try Data(contentsOf: marker)
        let moved = folder.appending(path: "外部.json")
        try fm.moveItem(at: marker, to: moved)
        try fm.createSymbolicLink(at: marker, withDestinationURL: moved)
        let visible = try await library.catalog()
        do { _ = try await library.updateGroups(.create("写入"), from: visible); XCTFail("不能写入链接") } catch { }
        XCTAssertEqual(try Data(contentsOf: moved), content)
        try fm.removeItem(at: marker)
        try fm.moveItem(at: moved, to: marker)
        let link = folder.appending(path: "链接")
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        do { _ = try await BookLibrary(root: link).updateGroups(.create("写入"), from: original); XCTFail("不能跟随链接") }
        catch { }
        XCTAssertEqual(try Data(contentsOf: marker), content)
    }

    func testGroupLifecycleKeepsTitlesOrderAndRecords() async throws {
        let library = BookLibrary(root: root)
        let first = try await library.importPDF(from: sample("同名", pages: 6))
        let notes = try writeRecord(for: first, pageIndex: 2)
        let pdf = try Data(contentsOf: first.url)
        var draft = ChapterDraft(book: first)
        try draft.apply(.split(title: "下篇", firstPage: 3), at: 0)
        _ = try await library.saveChapters(draft, for: first)
        let chapterFile = first.url.deletingLastPathComponent().appending(path: "chapters.json")
        let chapters = try Data(contentsOf: chapterFile)
        let second = try await library.importPDF(from: sample("同名", pages: 3))
        let initial = try await library.catalog()
        var catalog = try await library.updateGroups(.create("  ＡＩ　"), from: initial)
        let ai = try XCTUnwrap(catalog.groups.first?.id)
        XCTAssertEqual(catalog.groups.first?.name, "ＡＩ")
        XCTAssertTrue(catalog.visible(in: .group(ai)).isEmpty)
        catalog = try await library.updateGroups(.create("在读"), from: catalog)
        let reading = try XCTUnwrap(catalog.groups.last?.id)
        catalog = try await library.updateGroups(.membership(first.id, [ai, reading]), from: catalog)
        XCTAssertEqual(catalog.ungroupedCount, 1)
        XCTAssertEqual(catalog.visible(in: .ungrouped).map(\.id), [second.id])
        XCTAssertEqual(catalog.visible(in: .group(ai)).map(\.id), [first.id])
        XCTAssertEqual(catalog.codes, initial.codes)
        XCTAssertTrue(first.id.uppercased().hasPrefix(try XCTUnwrap(catalog.codes[first.id])))
        XCTAssertNotEqual(catalog.codes[first.id], catalog.codes[second.id])
        XCTAssertEqual(catalog.groups(for: first.id).map(\.name), ["ＡＩ", "在读"])
        catalog = try await library.updateGroups(.books(reading, [second.id, first.id]), from: catalog)
        XCTAssertEqual(catalog.ungroupedCount, 0)
        XCTAssertEqual(catalog.visible(in: .group(reading)).map(\.id), [second.id, first.id])
        XCTAssertTrue(catalog.visible(in: .ungrouped).isEmpty)
        catalog = try await library.updateGroups(.rename(ai, to: "算法"), from: catalog)
        XCTAssertEqual(catalog.groups.map(\.id), [ai, reading])
        XCTAssertEqual(catalog.groups(for: first.id).map(\.name), ["算法", "在读"])
        let restart = BookLibrary(root: root)
        let reopened = try await restart.catalog()
        XCTAssertEqual(reopened, catalog)
        let dissolved = try await restart.updateGroups(.delete(reading), from: reopened)
        XCTAssertEqual(dissolved.groups(for: first.id).map(\.id), [ai])
        XCTAssertEqual(dissolved.visible(in: .ungrouped).map(\.id), [second.id])
        XCTAssertEqual(dissolved.resolved(.group(reading)), .all)
        XCTAssertEqual(dissolved.books, initial.books)
        let active = try await restart.current()
        XCTAssertEqual(active?.id, second.id)
        XCTAssertEqual(try Data(contentsOf: recordURL(first)), notes)
        XCTAssertEqual(try Data(contentsOf: chapterFile), chapters)
        XCTAssertEqual(try Data(contentsOf: first.url), pdf)
    }

    func testSearchAndGroupAreIntersectedAndHiddenSelectionsArePreserved() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("AI 第一册", pages: 2))
        let b = try await library.importPDF(from: sample("AI 第二册", pages: 3))
        let c = try await library.importPDF(from: sample("历史", pages: 4))
        let initial = try await library.catalog()
        var catalog = try await library.updateGroups(.create("研究"), from: initial)
        let id = try XCTUnwrap(catalog.groups.first?.id)
        catalog = try await library.updateGroups(.books(id, [a.id, c.id]), from: catalog)
        XCTAssertEqual(catalog.visible(in: .group(id), matching: LibrarySearch("AI")).map(\.id), [a.id])
        XCTAssertEqual(catalog.visible(in: .ungrouped, matching: LibrarySearch("ai")).map(\.id), [b.id])
        XCTAssertTrue(catalog.visible(in: .all, matching: LibrarySearch("研究")).isEmpty)
        XCTAssertEqual(catalog.visible(in: .group(id), matching: LibrarySearch(" ")).map(\.id), [c.id, a.id])
        var selection = try XCTUnwrap(catalog.groups.first?.bookIDs)
        let shown = catalog.visible(in: .all, matching: LibrarySearch("第二"))
        selection.insert(try XCTUnwrap(shown.first?.id))
        let added = try await library.updateGroups(.books(id, selection), from: catalog)
        XCTAssertEqual(added.visible(in: .group(id)).map(\.id), [c.id, b.id, a.id])
        let removed = try await library.updateGroups(.membership(a.id, []), from: added)
        XCTAssertEqual(removed.visible(in: .ungrouped).map(\.id), [a.id])
    }

    func testEmptyGroupsBeforeFirstImportAndAfterLastDeletionSurvive() async throws {
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(root: root)
        let blank = try await library.catalog()
        XCTAssertTrue(blank.groups.isEmpty)
        let made = try await library.updateGroups(.create("待读"), from: blank)
        let first = try await library.importPDF(from: sample("读本", pages: 3))
        let imported = try await library.catalog()
        XCTAssertEqual(imported.groups, made.groups)
        XCTAssertEqual(imported.visible(in: .ungrouped).map(\.id), [first.id])
        let assigned = try await library.updateGroups(.books(made.groups[0].id, [first.id]), from: imported)
        _ = try await library.delete(assigned.books[0])
        let restart = BookLibrary(root: root)
        let empty = try await restart.catalog()
        XCTAssertEqual(empty, made)
        let without = try await restart.updateGroups(.delete(made.groups[0].id), from: empty)
        XCTAssertTrue(without.groups.isEmpty)
        let active = try await restart.current()
        XCTAssertNil(active)
    }

    func testRejectsReservedEmptyMultilineAndEquivalentNamesOrUnknownTargets() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("样书", pages: 2))
        let initial = try await library.catalog()
        let a = try await library.updateGroups(.create("AI"), from: initial)
        let b = try await library.updateGroups(.create("在读"), from: a)
        let before = try Data(contentsOf: marker)
        let invalid: [LibraryGroupEdit] = [
            .create(""), .create("　 \n\t"), .create(" x\ny "), .create("a\u{0}b"), .create(" 全部 "),
            .create("未分组"), .create("ａｉ "), .create("\u{200D}\u{FE0F}"),
            .rename(b.groups[1].id, to: "ai"), .delete(UUID()),
            .books(b.groups[1].id, ["other"]), .membership(book.id, [UUID()]),
            .membership("missing", [b.groups[0].id])
        ]
        for action in invalid {
            do { _ = try await library.updateGroups(action, from: b); XCTFail("非法编辑不应生效") }
            catch is LibraryGroupError { }
            XCTAssertEqual(try Data(contentsOf: marker), before)
        }
    }

    func testBookEditorCreatesGroupsOnlyOnSaveAndRejectsDuplicateSubmissions() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("读本", pages: 2))
        let original = try await library.catalog()
        let group = LibraryGroup(name: "学习")
        let edit = LibraryGroupEdit.membership(book.id, [group.id], adding: [group])
        let before = try Data(contentsOf: marker)
        let preview = try original.applying(edit)
        XCTAssertEqual(preview.groups(for: book.id).map(\.name), ["学习"])
        XCTAssertEqual(try Data(contentsOf: marker), before)
        let saved = try await library.updateGroups(edit, from: original)
        XCTAssertEqual(saved, preview)
        do { _ = try await library.updateGroups(edit, from: original); XCTFail("重复提交") }
        catch LibraryGroupError.stale { }
        let result = try await library.catalog()
        XCTAssertEqual(result, saved)
    }
}
