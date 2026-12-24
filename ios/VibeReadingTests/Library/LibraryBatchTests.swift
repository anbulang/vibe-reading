import XCTest
@testable import VibeReading

final class LibraryBatchTests: LibraryTestCase {
    private let a = ShelfBook(id: "aaaaaa01", title: "读本 2", pageCount: 3)
    private let b = ShelfBook(id: "aaaaaa02", title: "读本 2", pageCount: 7, isPinned: true)
    private let c = ShelfBook(id: "c", title: "读本 10", pageCount: 8)
    private let d = ShelfBook(id: "d", title: "笔记", pageCount: 5)

    func testBatchJoinsAndLeavesOnlySpecifiedGroupsKeepingMixedMemberships() throws {
        let join = LibraryGroup(name: "加入", bookIDs: [a.id, d.id])
        let leave = LibraryGroup(name: "移出", bookIDs: [b.id, c.id])
        let mixed = LibraryGroup(name: "保持", bookIDs: [b.id, d.id])
        let all = LibraryGroup(name: "已加入", bookIDs: [a.id, b.id])
        let catalog = LibraryCatalog(books: [a, b, c, d], groups: [join, leave, mixed, all])
        var draft = LibraryGroupBatch(bookIDs: [a.id, b.id])
        XCTAssertEqual(draft.count(in: mixed), 1)
        XCTAssertEqual(draft.count(in: all), 2)
        draft.set(.join, for: all)
        draft.set(.leave, for: LibraryGroup(name: "空组"))
        XCTAssertTrue(draft.changes.isEmpty)
        draft.set(.join, for: join)
        draft.set(.leave, for: leave)
        draft.set(.leave, for: mixed)
        draft.set(.keep, for: mixed)
        let updated = try catalog.applying(.batch(draft))
        XCTAssertEqual(updated.books, [a, b, c, d])
        XCTAssertEqual(updated.groups.map(\.bookIDs), [[a.id, b.id, d.id], [c.id], [b.id, d.id], [a.id, b.id]])
        XCTAssertEqual(catalog.groups, [join, leave, mixed, all])
    }

    func testDraftGroupCanBeAbandonedAndOnlyChosenNamesAreCreated() throws {
        let kept = LibraryGroup(name: "已有组", bookIDs: [b.id, c.id])
        let catalog = LibraryCatalog(books: [a, b, c], groups: [kept])
        let wanted = LibraryGroup(name: "  共同阅读  ")
        let skipped = LibraryGroup(name: "放弃创建")
        var draft = LibraryGroupBatch(bookIDs: [a.id, b.id])
        draft.add(skipped)
        draft.add(wanted)
        draft.set(.keep, for: skipped)
        let updated = try catalog.applying(.batch(draft))
        XCTAssertEqual(updated.groups.map(\.name), ["已有组", "共同阅读"])
        XCTAssertEqual(updated.groups.map(\.bookIDs), [[b.id, c.id], [a.id, b.id]])
        XCTAssertEqual(updated.groups.last?.id, wanted.id)
    }

    func testInvalidBatchCannotDropMembersOrInjectUnselectedBooks() throws {
        let group = LibraryGroup(name: "笔记组", bookIDs: [c.id])
        let catalog = LibraryCatalog(books: [a, b, c], groups: [group])
        for ids: Set<String> in [[], [a.id, "不存在"]] {
            var draft = LibraryGroupBatch(bookIDs: ids)
            draft.set(.join, for: group)
            XCTAssertThrowsError(try catalog.applying(.batch(draft)))
        }
        for invalid in [LibraryGroup(name: "全部"), LibraryGroup(name: " 笔记组 "),
                        LibraryGroup(id: group.id, name: "旧标识"), LibraryGroup(name: "夹带", bookIDs: [c.id])] {
            var draft = LibraryGroupBatch(bookIDs: [a.id, b.id])
            draft.set(.join, for: group)
            draft.add(invalid)
            XCTAssertThrowsError(try catalog.applying(.batch(draft)))
        }
        var stale = LibraryGroupBatch(bookIDs: [a.id, b.id])
        stale.set(.join, for: group)
        stale.set(.join, for: LibraryGroup(name: "已被删除"))
        XCTAssertThrowsError(try catalog.applying(.batch(stale)))
    }

    func testSavingMixedBatchPersistsTogetherWithoutChangingBooksProgressOrCurrent() async throws {
        let library = BookLibrary(root: root)
        let first = try await library.importPDF(from: sample("第一册", pages: 2))
        let second = try await library.importPDF(from: sample("第二册", pages: 3))
        let third = try await library.importPDF(from: sample("第三册", pages: 4))
        let note = try writeRecord(for: third, pageIndex: 2)
        let books = try await library.shelf()
        _ = try await library.setPinned(true, for: books[2])
        let catalog = try await library.catalog()
        let initial = LibraryGroup(name: "借阅")
        let original = try await library.updateGroups(.membership(first.id, [initial.id], adding: [initial]),
                                                      from: catalog)
        let before = try Data(contentsOf: marker)
        var draft = LibraryGroupBatch(bookIDs: [first.id, third.id])
        draft.set(.leave, for: original.groups[0])
        draft.add(LibraryGroup(name: "读书会"))
        XCTAssertEqual(try Data(contentsOf: marker), before)
        let full = BookLibrary(root: root, writeCurrent: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do { _ = try await full.updateGroups(.batch(draft), from: original); XCTFail("不得部分提交") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try Data(contentsOf: marker), before)
        let saved = try await library.updateGroups(.batch(draft), from: original)
        let fresh = BookLibrary(root: root)
        let reloaded = try await fresh.catalog()
        XCTAssertEqual(reloaded, saved)
        XCTAssertEqual(reloaded.books, catalog.books)
        XCTAssertEqual(reloaded.groups.map(\.bookIDs), [[], [first.id, third.id]])
        XCTAssertEqual(reloaded.visible(in: .ungrouped).map(\.id), [second.id])
        XCTAssertEqual(try Data(contentsOf: recordURL(third)), note)
        let active = try await fresh.current()
        XCTAssertEqual(active?.id, third.id)
        let finalData = try Data(contentsOf: marker)
        do { _ = try await library.updateGroups(.batch(draft), from: original); XCTFail("不允许重复保存旧草稿") }
        catch LibraryGroupError.stale { }
        XCTAssertEqual(try Data(contentsOf: marker), finalData)
    }

    func testRefreshFailurePreservesSelectionWithoutOfferingAddUntilCancelledOrEmpty() {
        var shelf = LibraryShelfState()
        let catalog = LibraryCatalog(books: [a, b])
        shelf.phase = .loaded(catalog)
        XCTAssertTrue(shelf.canAddPDF)
        shelf.selection = LibrarySelection()
        shelf.selection?.toggle(a.id)
        XCTAssertFalse(shelf.canAddPDF)
        shelf.phase = .failed
        XCTAssertFalse(shelf.canAddPDF)
        shelf.phase = .loading
        shelf.phase = .loaded(catalog)
        XCTAssertEqual(shelf.selection?.ids, [a.id])
        XCTAssertFalse(shelf.canAddPDF)
        shelf.phase = .failed
        shelf.selection = nil
        XCTAssertTrue(shelf.canAddPDF)
        shelf.phase = .loaded(catalog)
        shelf.selection = LibrarySelection()
        shelf.selection?.toggle(b.id)
        shelf.phase = .loaded(LibraryCatalog(books: []))
        XCTAssertNil(shelf.selection)
        XCTAssertTrue(shelf.canAddPDF)
    }

    func testSelectAllOnlyChangesMatchesAndRetainsHiddenBooks() {
        let group = LibraryGroup(name: "课程", bookIDs: [a.id, c.id, d.id])
        let catalog = LibraryCatalog(books: [a, b, c, d], groups: [group])
        let matches = catalog.visible(in: .group(group.id), matching: LibrarySearch("读本"))
        let others = catalog.visible(in: .ungrouped)
        var selection = LibrarySelection()
        selection.toggle(b.id)
        selection.toggle(a.id)
        XCTAssertFalse(selection.summary(in: matches).allSelected)
        XCTAssertEqual(selection.summary(in: matches).hiddenCount, 1)
        selection.toggleAll(in: matches)
        XCTAssertEqual(selection.ids, [a.id, b.id, c.id])
        XCTAssertTrue(selection.summary(in: matches).allSelected)
        XCTAssertEqual(selection.summary(in: others).hiddenCount, 2)
        selection.toggleAll(in: [])
        XCTAssertFalse(selection.summary(in: []).allSelected)
        XCTAssertEqual(selection.summary(in: []).hiddenCount, 3)
        selection.toggleAll(in: Array(matches.reversed()))
        XCTAssertEqual(selection.ids, [b.id])
        selection.toggle(b.id)
        XCTAssertTrue(selection.ids.isEmpty)
    }

    func testReviewFreezesEverySelectedRowIncludingHiddenAndNamesakes() throws {
        let catalog = LibraryCatalog(books: [c, a, d, b])
        var selection = LibrarySelection()
        selection.toggleAll(in: [c, a, b])
        let review = try XCTUnwrap(selection.review(in: catalog, visible: [a, d], sort: LibrarySort(.title),
                                                     currentID: c.id))
        selection.toggleAll(in: catalog.books)
        XCTAssertEqual(review.books, [b, a, c])
        XCTAssertEqual(review.hiddenIDs, [c.id, b.id])
        XCTAssertEqual(review.currentID, c.id)
        XCTAssertEqual(review.codes[a.id], "AAAAAA01")
        XCTAssertEqual(review.codes[b.id], "AAAAAA02")
        XCTAssertEqual(catalog.books, [c, a, d, b])
    }

    func testReviewCannotSilentlyDropStaleIDsAndUsesCodesFromWholeLibrary() throws {
        let catalog = LibraryCatalog(books: [a, b])
        var selection = LibrarySelection()
        XCTAssertNil(selection.review(in: catalog, visible: [], sort: LibrarySort(), currentID: a.id))
        selection.toggle(b.id)
        let review = try XCTUnwrap(selection.review(in: catalog, visible: [], sort: LibrarySort(), currentID: a.id))
        XCTAssertEqual(review.codes[b.id], "AAAAAA02")
        XCTAssertEqual(review.hiddenIDs, [b.id])
        XCTAssertNil(review.currentID)
        selection.toggle("已不存在")
        XCTAssertNil(selection.review(in: catalog, visible: [b], sort: LibrarySort(), currentID: a.id))
    }
}
