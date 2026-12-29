import UIKit
import XCTest

@MainActor
final class LibraryJourneyTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func importBooks(_ app: XCUIApplication, expecting summary: String) {
        tap(app.buttons["library.addPDF"])
        tap(app.buttons["library.import"])
        let counts = app.staticTexts["library.import.summary"]
        XCTAssertTrue(counts.waitForExistence(timeout: 10))
        assertPage("导入结果", in: app)
        XCTAssertEqual(counts.label, summary)
    }

    func testAddPDFOffersBothActionsAndOpeningOneStartsReading() {
        let app = launch(extra: ["-vr-empty-library", "-vr-import-single"])
        assertLibraryHome(app)
        tap(app.buttons["library.addPDF"])
        let open = app.buttons["book.open"]
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(open.label.contains("打开一本"))
        XCTAssertTrue(app.buttons["library.import"].label.contains("批量导入"))
        capture("Pages-Add-PDF")
        tap(open)
        waitForReader(app)
        XCTAssertFalse(app.staticTexts["library.import.summary"].exists)
        showLibrary(app)
        XCTAssertTrue(row(app, "教材", containing: "正在读").exists)
        XCTAssertEqual(app.buttons.matching(identifier: "library.addPDF").count, 1)
    }

    func testLibraryImportShowsReasonsAndDoesNotReplaceCurrentConversation() {
        let app = launch(extra: ["-vr-import-mixed"])
        tap(app.buttons["card.open"])
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        showLibrary(app)
        importBooks(app, expecting: "导入 2 本 · 跳过 2 份 · 失败 1 份")
        capture("Pages-Import")
        let items = app.descendants(matching: .any)
        for (index, file, detail) in [(3, "无效.pdf", "无法读取"), (0, "滑动窗口.pdf", "书库已有"),
                                      (2, "教材副本.pdf", "本次导入")] {
            let item = items["library.import.entry.\(index)"]
            XCTAssertTrue(item.waitForExistence(timeout: 6))
            XCTAssertTrue(item.label.contains(file))
            XCTAssertTrue(item.label.contains(detail))
        }
        tap(app.buttons["library.import.done"])
        XCTAssertTrue(row(app, "教材", containing: "第 1 页").exists)
        XCTAssertTrue(row(app, "讲义", containing: "第 1 页").exists)
        importBooks(app, expecting: "导入 0 本 · 跳过 4 份 · 失败 1 份")
        XCTAssertFalse(app.buttons["library.import.select"].exists)
        tap(app.buttons["library.import.done"])
        tap(row(app, "滑动窗口", containing: "正在读"))
        waitForReader(app)
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
    }

    func testLibraryImportSelectsOnlyNewBooksForGroupingAcrossFilters() {
        let app = launch(extra: ["-vr-import-mixed"])
        showLibrary(app)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
        importBooks(app, expecting: "导入 2 本 · 跳过 2 份 · 失败 1 份")
        tap(app.buttons["library.import.select"])
        let first = row(app, "教材", containing: "第 1 页")
        let second = row(app, "讲义", containing: "第 1 页")
        let old = row(app, "滑动窗口", containing: "正在读")
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(second.isSelected)
        XCTAssertFalse(old.isSelected)
        // 选中新书会清空搜索。若仍在搜索，返回时键盘会重新弹起，首次点分组只会收起键盘。
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        capture("Pages-ImportedSelection")
        tap(app.buttons["library.batch.groups"])
        assertFormWindow("批量分组", in: app)
        newGroup("imported", in: app)
        tap(app.buttons["groups.save"])
        XCTAssertTrue(app.buttons["library.select"].waitForExistence(timeout: 6))
        XCTAssertTrue(first.label.contains("imported"))
        XCTAssertTrue(second.label.contains("imported"))
        XCTAssertFalse(old.label.contains("imported"))
    }

    func testLibraryImportSingleAndRepeatKeepLibraryHomeAndFilters() {
        let app = launch(extra: ["-vr-empty-library", "-vr-import-single"])
        XCTAssertTrue(app.launchArguments.contains("-vr-automation"), "批量导入不能覆盖手动样书的续读记录")
        assertLibraryHome(app)
        importBooks(app, expecting: "导入 1 本 · 跳过 0 份 · 失败 0 份")
        tap(app.buttons["library.import.done"])
        XCTAssertTrue(row(app, "教材", containing: "第 1 页").exists)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("missing")
        importBooks(app, expecting: "导入 0 本 · 跳过 1 份 · 失败 0 份")
        XCTAssertFalse(app.buttons["library.import.select"].exists)
        tap(app.buttons["library.import.done"])
        assertLibraryHome(app)
        XCTAssertEqual(search.value as? String, "missing")
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.terminate()
        let resumed = launch(resume: true)
        XCTAssertTrue(resumed.launchArguments.contains("-vr-automation"), "只能重开自动化样书")
        assertLibraryHome(resumed)
        XCTAssertTrue(row(resumed, "教材", containing: "第 1 页").exists)
    }

    func testImportDoneRestoresVisibleQueryWhenKeyboardHasAlreadyClosed() {
        let app = launch(extra: ["-vr-import-single"])
        showLibrary(app)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
        // 系统文件选择器会先收起键盘。用切换布局让隔离样书也覆盖搜索框失焦后才收到文件的情况。
        switchTo("列表", in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "missing")
        importBooks(app, expecting: "导入 1 本 · 跳过 0 份 · 失败 0 份")
        tap(app.buttons["library.import.done"])
        assertPage("书库", in: app)
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
        XCTAssertEqual(search.value as? String, "missing")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        tap(app.buttons["library.clearSearch"])
        XCTAssertTrue(row(app, "教材", containing: "第 1 页").exists)
    }

    func testSearchIsShortAndClearableInsideTheResultsPane() {
        let app = launch()
        showLibrary(app)
        let search = app.textFields["library.search"]
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertLessThan(search.frame.width, app.frame.width / 2)
        XCTAssertGreaterThan(search.frame.minX, app.buttons["library.scope.all"].frame.maxX)
        XCTAssertLessThan(search.frame.maxX, app.buttons["library.sort"].frame.minX)
        tap(search)
        search.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
        tap(app.buttons["library.search.clear"])
        XCTAssertTrue(row(app, "滑动窗口", containing: "正在读").exists)
        XCTAssertTrue(app.buttons["library.search.clear"].waitForNonExistence(timeout: 6))
    }

    func testAccessibilitySearchCanExpandFilterAndCancel() {
        let app = launch(extra: ["-UIPreferredContentSizeCategoryName",
                                 UIContentSizeCategory.accessibilityMedium.rawValue])
        showLibrary(app)
        XCTAssertTrue(app.buttons["library.scope"].waitForExistence(timeout: 6), "辅助字号应将分组收进菜单")
        tap(app.buttons["library.search.show"])
        let search = app.textFields["library.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
        search.typeText("missing")
        switchTo("列表", in: app)
        XCTAssertEqual(search.value as? String, "missing")
        XCTAssertTrue(app.buttons["library.sort"].isHittable)
        tap(app.buttons["library.search.cancel"])
        XCTAssertTrue(app.buttons["library.search.show"].waitForExistence(timeout: 6))
        XCTAssertTrue(row(app, "滑动窗口", containing: "正在读").exists)
    }

    func testBatchDeleteRequiresReviewAndCancelRetainsSelection() {
        let app = launch()
        showLibrary(app)
        let first = row(app, "滑动窗口", containing: "正在读")
        let second = row(app, "第二本样书", containing: "第 3 页")
        let currentID = first.identifier
        let otherID = second.identifier
        rename(second, to: "atlas", in: app)
        tap(app.buttons["library.select"])
        XCTAssertFalse(app.buttons["library.addPDF"].exists)
        XCTAssertFalse(app.buttons["library.batch.groups"].isEnabled)
        XCTAssertFalse(app.buttons["library.batch.delete"].isEnabled)
        tap(app.buttons[currentID])
        XCTAssertTrue(app.buttons[currentID].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons[currentID.replacingOccurrences(of: "library.book.", with: "library.actions.")].exists)
        switchTo("列表", in: app)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("atlas")
        XCTAssertTrue(app.buttons[currentID].waitForNonExistence(timeout: 6))
        tap(app.buttons["library.selectAll"])
        XCTAssertTrue(app.buttons[otherID].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertTrue(app.staticTexts["library.batch.hidden"].label.contains("1 本"))
        tap(app.buttons["library.batch.delete"])
        let warning = app.staticTexts["library.batch.warning"]
        XCTAssertTrue(warning.waitForExistence(timeout: 6))
        assertPage("确认删除", in: app)
        for text in ["无法撤销", "本机 PDF 副本", "分组归属", "阅读进度", "手动分章", "卡片",
                     "对话", "草稿", "手写", "讲解草稿", "历次讲解", "录音", "录屏", "原始 PDF 不受影响"] {
            XCTAssertTrue(warning.label.contains(text), text)
        }
        let current = currentID.replacingOccurrences(of: "library.book.", with: "library.batch.review.")
        let hidden = app.descendants(matching: .any)[current]
        XCTAssertTrue(hidden.waitForExistence(timeout: 6))
        XCTAssertTrue(hidden.label.contains("滑动窗口"))
        XCTAssertTrue(hidden.label.contains("正在读"))
        XCTAssertTrue(hidden.label.contains("不在当前结果"))
        XCTAssertTrue(app.buttons["library.batch.delete.confirm"].label.contains("2 本"))
        capture("Pages-Delete")
        tap(app.buttons["library.batch.delete.cancel"])
        XCTAssertTrue(app.buttons[otherID].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertEqual(search.value as? String, "atlas")
        tap(app.buttons["library.selectAll"])
        XCTAssertTrue(app.buttons[otherID].wait(for: \.isSelected, toEqual: false, timeout: 6))
        XCTAssertTrue(app.buttons["library.batch.delete"].isEnabled)
        tap(app.buttons["library.selection.cancel"])
        XCTAssertTrue(app.buttons["library.select"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons[otherID].exists)
    }

    func testBatchGroupEditingKeepsMixedMembershipAndCancellingKeepsPicks() {
        let app = launch()
        showLibrary(app)
        let first = row(app, "滑动窗口", containing: "正在读")
        let second = row(app, "第二本样书", containing: "第 3 页")
        choose("设置分组", on: first, in: app)
        newGroup("one", in: app)
        tap(app.buttons["groups.save"])
        tap(app.buttons["library.manageGroups"])
        let group = groupRow("one", in: app)
        let groupID = String(group.identifier.dropFirst("groups.row.".count))
        tap(app.buttons["groups.done"])
        tap(app.buttons["library.select"])
        tap(app.buttons["library.selectAll"])
        selectScope(groupID, in: app)
        XCTAssertTrue(app.staticTexts["library.batch.hidden"].waitForExistence(timeout: 6))
        tap(app.buttons["library.batch.groups"])
        newGroup("cancelled", in: app)
        tap(app.buttons["groups.cancel"])
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 6))
        tap(app.buttons["library.batch.groups"])
        XCTAssertFalse(app.staticTexts["cancelled"].exists)
        XCTAssertTrue(app.staticTexts["已加入 1 / 2 本"].waitForExistence(timeout: 6))
        newGroup("both", in: app)
        tap(app.buttons["groups.save"])
        XCTAssertTrue(app.buttons["library.select"].waitForExistence(timeout: 6))
        XCTAssertTrue(first.label.contains("one"))
        XCTAssertTrue(first.label.contains("both"))
        selectScope("all", in: app)
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        XCTAssertTrue(second.label.contains("both"))
        XCTAssertFalse(second.label.contains("one"))
        for option in ["全部加入", "全部移出"] {
            tap(app.buttons["library.select"])
            tap(app.buttons["library.selectAll"])
            tap(app.buttons["library.batch.groups"])
            tap(app.segmentedControls["groups.batch." + groupID].buttons[option])
            tap(app.buttons["groups.save"])
            XCTAssertTrue(app.buttons["library.select"].waitForExistence(timeout: 6))
            XCTAssertEqual(first.label.contains("one"), option == "全部加入")
            XCTAssertEqual(second.label.contains("one"), option == "全部加入")
            XCTAssertTrue(first.label.contains("both"))
            XCTAssertTrue(second.label.contains("both"))
        }
    }

    func testBatchDeletionOfNamesakesRequiresConfirmationAndLeavesLibraryEmptyOnRelaunch() {
        let app = launch()
        showLibrary(app)
        let current = row(app, "滑动窗口", containing: "正在读")
        let other = row(app, "第二本样书", containing: "第 3 页")
        let ids = [current.identifier, other.identifier]
        rename(current, to: "atlas", in: app)
        rename(other, to: "atlas", in: app)
        tap(app.buttons["library.select"])
        tap(app.buttons["library.selectAll"])
        XCTAssertFalse(app.buttons["library.settings"].exists)
        tap(app.buttons["library.batch.delete"])
        for id in ids {
            let key = id.replacingOccurrences(of: "library.book.", with: "library.batch.review.")
            let item = app.descendants(matching: .any)[key]
            XCTAssertTrue(item.waitForExistence(timeout: 6))
            XCTAssertTrue(item.label.contains("atlas"))
            XCTAssertTrue(item.label.contains(id.dropFirst("library.book.".count).prefix(6).uppercased()))
        }
        tap(app.buttons["library.batch.delete.confirm"])
        XCTAssertTrue(app.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["library.addPDF"].isHittable)
        XCTAssertFalse(app.buttons["library.select"].exists)
        assertLibraryHome(app)
        app.terminate()
        let resumed = launch(resume: true)
        assertLibraryHome(resumed)
        XCTAssertTrue(resumed.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
    }

    func testBatchModeDeletingOnlyOtherBookReturnsToCurrentChat() {
        let app = launch()
        tap(app.buttons["card.open"])
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        showLibrary(app)
        let other = row(app, "第二本样书", containing: "第 3 页")
        tap(app.buttons["library.select"])
        tap(other)
        tap(app.buttons["library.batch.delete"])
        tap(app.buttons["library.batch.delete.confirm"])
        XCTAssertTrue(other.waitForNonExistence(timeout: 6))
        tap(row(app, "滑动窗口", containing: "正在读"))
        waitForReader(app)
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
    }

    private func pickSort(_ option: String, expect label: String, in app: XCUIApplication) {
        let menu = app.buttons["library.sort"]
        tap(menu)
        tap(app.buttons["library.sort." + option])
        XCTAssertTrue(menu.wait(for: \.label, toEqual: "排序，" + label, timeout: 6))
    }

    private func assertFirst(_ id: String, in app: XCUIApplication) {
        let books = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library.book."))
        XCTAssertTrue(books.firstMatch.wait(for: \.identifier, toEqual: id, timeout: 6))
    }

    func testPinsAndSortingKeepReaderAndSurviveRelaunch() {
        let app = launch()
        tap(app.buttons["card.open"])
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        showLibrary(app)
        let current = row(app, "滑动窗口", containing: "正在读").identifier
        let other = row(app, "第二本样书", containing: "第 3 页").identifier
        XCTAssertEqual(app.buttons["library.sort"].label, "排序，最近阅读时间，由新到旧")
        choose("置顶", on: app.buttons[other], in: app)
        XCTAssertEqual(row(app, "第二本样书", containing: "已置顶").identifier, other)
        assertFirst(other, in: app)
        switchTo("列表", in: app)
        pickSort("imported", expect: "导入时间，由新到旧", in: app)
        pickSort("reverse", expect: "导入时间，由旧到新", in: app)
        tap(app.buttons[current])
        waitForReader(app)
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        app.terminate()

        let resumed = launch(resume: true)
        showLibrary(resumed)
        XCTAssertTrue(resumed.buttons["library.sort"].wait(for: \.label, toEqual: "排序，导入时间，由旧到新", timeout: 6))
        XCTAssertTrue(layoutButton("列表", in: resumed).isSelected)
        XCTAssertEqual(row(resumed, "滑动窗口", containing: "正在读").identifier, current)
        XCTAssertEqual(row(resumed, "第二本样书", containing: "已置顶").identifier, other)
        choose("取消置顶", on: resumed.buttons[other], in: resumed)
        pickSort("recent", expect: "最近阅读时间，由新到旧", in: resumed)
        assertFirst(current, in: resumed)
        XCTAssertFalse(resumed.buttons[other].label.contains("已置顶"))
    }

    func testPinnedBooksFollowNameReadingAndImportOrderInBothLayouts() {
        let app = launch()
        showLibrary(app)
        let a = row(app, "滑动窗口", containing: "正在读").identifier
        let b = row(app, "第二本样书", containing: "第 3 页").identifier
        rename(app.buttons[a], to: "volume 10", in: app)
        rename(app.buttons[b], to: "volume 2", in: app)
        choose("置顶", on: app.buttons[a], in: app)
        XCTAssertTrue(row(app, "volume 10", containing: "已置顶").label.contains("正在读"))
        choose("置顶", on: app.buttons[b], in: app)
        XCTAssertEqual(row(app, "volume 2", containing: "已置顶").identifier, b)
        assertFirst(a, in: app)
        pickSort("title", expect: "书名，升序", in: app)
        assertFirst(b, in: app)
        switchTo("列表", in: app)
        pickSort("reverse", expect: "书名，降序", in: app)
        assertFirst(a, in: app)
        pickSort("imported", expect: "导入时间，由新到旧", in: app)
        assertFirst(a, in: app)
        pickSort("reverse", expect: "导入时间，由旧到新", in: app)
        assertFirst(b, in: app)
        tap(app.buttons[b])
        waitForReader(app)
        showLibrary(app)
        pickSort("forward", expect: "导入时间，由新到旧", in: app)
        assertFirst(a, in: app)
        pickSort("recent", expect: "最近阅读时间，由新到旧", in: app)
        assertFirst(b, in: app)
        pickSort("reverse", expect: "最近阅读时间，由旧到新", in: app)
        assertFirst(a, in: app)
    }

    func testPinAndSortWithinSearchKeepGroupAndExcludeHiddenPinnedBooks() {
        let app = launch()
        showLibrary(app)
        let current = row(app, "滑动窗口", containing: "正在读")
        let other = row(app, "第二本样书", containing: "第 3 页").identifier
        choose("置顶", on: current, in: app)
        _ = row(app, "滑动窗口", containing: "已置顶")
        rename(app.buttons[other], to: "atlas", in: app)
        choose("设置分组", on: app.buttons[other], in: app)
        newGroup("study", in: app)
        tap(app.buttons["groups.save"])
        tap(app.buttons["library.manageGroups"])
        let group = groupRow("study", in: app)
        let groupID = String(group.identifier.dropFirst("groups.row.".count))
        tap(app.buttons["groups.done"])
        selectScope(groupID, in: app)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("atla")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pickSort("title", expect: "书名，升序", in: app)
        // 横屏时键盘会挡住网格第一行的「⋯」。排序后应能直接管理匹配的书。
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "atla")
        capture("Shelf-filter-sorted")
        choose("置顶", on: app.buttons[other], in: app)
        XCTAssertEqual(row(app, "atlas", containing: "已置顶").identifier, other)
        XCTAssertEqual(search.value as? String, "atla")
        assertScope(groupID, named: "study", in: app)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library.book.")).count, 1)
    }

    private func layoutButton(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.segmentedControls["library.layout"].buttons[name]
    }

    private func switchTo(_ layout: String, in app: XCUIApplication) {
        let button = layoutButton(layout, in: app)
        tap(button)
        XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 6))
    }

    func testGridAndListLayOutTheSameBooksAndRememberTheChoice() {
        let app = launch()
        showLibrary(app)
        if app.frame.width >= 800 {
            XCTAssertFalse(app.buttons["继续阅读"].exists)
            checkAction("library.settings", title: "设置", in: app)
            let pick = app.buttons["library.select"]
            let add = app.buttons["library.addPDF"]
            let layout = app.segmentedControls["library.layout"]
            XCTAssertTrue(pick.isHittable)
            XCTAssertTrue(add.isHittable)
            for action in [pick, add] {
                XCTAssertGreaterThanOrEqual(min(action.frame.width, action.frame.height), 44)
                XCTAssertTrue(app.frame.contains(action.frame))
                XCTAssertFalse(action.frame.intersects(layout.frame))
            }
            let search = app.textFields["library.search"]
            if pick.frame.intersects(CGRect(x: 0, y: search.frame.minY, width: app.frame.width, height: search.frame.height)) {
                XCTAssertLessThanOrEqual(pick.frame.maxX, search.frame.minX)
                XCTAssertLessThanOrEqual(layout.frame.maxX, add.frame.minX)
            } else {
                XCTAssertLessThanOrEqual(add.frame.maxY, search.frame.minY)
            }
            XCTAssertEqual(add.frame.midY, pick.frame.midY, accuracy: 3)
        }
        let active = row(app, "滑动窗口", containing: "正在读")
        let other = row(app, "第二本样书", containing: "第 3 页")
        let id = active.identifier
        let all = app.buttons["library.scope.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 6))
        XCTAssertTrue(all.isSelected)
        XCTAssertTrue(all.label.contains("2 本"))
        XCTAssertLessThan(all.frame.maxX, active.frame.minX)
        XCTAssertFalse(app.buttons["library.scope"].exists)
        XCTAssertTrue(layoutButton("网格", in: app).isSelected)
        XCTAssertGreaterThan(other.frame.minX, active.frame.minX)
        let gridWidth = active.frame.width
        capture("Pages-Grid")
        switchTo("列表", in: app)
        XCTAssertGreaterThan(active.frame.width, gridWidth)
        XCTAssertGreaterThan(other.frame.minY, active.frame.minY)
        XCTAssertEqual(active.identifier, id)
        capture("Pages-List")
        tap(active)
        showLibrary(app)
        XCTAssertTrue(layoutButton("列表", in: app).wait(for: \.isSelected, toEqual: true, timeout: 6))
        app.terminate()
        let restored = launch(resume: true)
        showLibrary(restored)
        XCTAssertTrue(layoutButton("列表", in: restored).wait(for: \.isSelected, toEqual: true, timeout: 6))
        tap(row(restored, "第二本样书", containing: "第 3 页"))
        waitForReader(restored)
        assertPageNumber("3 / 4", in: restored)
        showLibrary(restored)
        switchTo("网格", in: restored)
        tap(restored.buttons[id])
        waitForReader(restored)
        XCTAssertTrue(restored.buttons["card.sample"].waitForExistence(timeout: 6))
    }

    func testAccessibilityTextMovesScopesIntoAMenuWithoutLosingGroupActions() {
        let app = launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        showLibrary(app)
        XCTAssertTrue(app.buttons["library.scope"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["library.scope.all"].exists)
        capture("Pages-Accessibility")
        selectScope("ungrouped", in: app)
        assertScope("ungrouped", named: "未分组", in: app)
        tap(app.buttons["library.manageGroups"])
        tap(app.buttons["groups.done"])
        assertScope("ungrouped", named: "未分组", in: app)
    }

    func testLayoutSwitchKeepsSearchScopeAndIndependentBookActions() {
        let app = launch()
        showLibrary(app)
        let target = row(app, "第二本样书", containing: "第 3 页")
        let id = target.identifier
        rename(target, to: "atlas", in: app)
        choose("设置分组", on: app.buttons[id], in: app)
        newGroup("reading", in: app)
        tap(app.buttons["groups.save"])
        tap(app.buttons["library.manageGroups"])
        let group = groupRow("reading", in: app)
        let groupID = String(group.identifier.dropFirst("groups.row.".count))
        tap(app.buttons["groups.done"])
        selectScope(groupID, in: app)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("atla")
        for layout in ["列表", "网格"] {
            if layout == "网格" { tap(search) }
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            switchTo(layout, in: app)
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertEqual(search.value as? String, "atla")
            assertScope(groupID, named: "reading", in: app)
            let book = row(app, "atlas", containing: "第 3 页")
            XCTAssertEqual(book.identifier, id)
            XCTAssertTrue(book.label.contains("reading"))
            choose("删除", on: book, in: app)
            tap(app.alerts.firstMatch.buttons["取消"])
            XCTAssertFalse(app.buttons["library.resume"].exists)
            XCTAssertTrue(app.buttons[id].exists)
        }
    }

    func testUnavailableBookAndCurrentConversationSurviveSwitchingLayouts() {
        let app = launch(extra: ["-vr-missing-copy"])
        tap(app.buttons["card.open"])
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        showLibrary(app)
        for layout in ["列表", "网格"] {
            switchTo(layout, in: app)
            let unavailable = row(app, "第二本样书", containing: "副本不可用")
            if layout == "列表" {
                let id = unavailable.identifier.replacingOccurrences(of: "library.book.", with: "library.actions.")
                let actions = app.buttons[id]
                capture("Pages-UnavailableList")
                if app.frame.width >= 800 {
                    XCTAssertGreaterThanOrEqual(app.frame.maxX - actions.frame.maxX, 90)
                }
                XCTAssertTrue(actions.isHittable)
            }
            choose("重命名", on: unavailable, in: app)
            tap(app.buttons["library.rename.cancel"])
            tap(unavailable)
            tap(app.alerts["无法打开"].buttons["知道了"])
        }
        tap(row(app, "滑动窗口", containing: "正在读"))
        waitForReader(app)
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
    }

    func testEmptyLibraryAllowsGroupSetupAndStillOffersImport() {
        let app = launch(extra: ["-vr-empty-library"])
        assertLibraryHome(app)
        tap(app.buttons["library.manageGroups"])
        assertFormWindow("管理分组", in: app)
        capture("Library-GroupWindow")
        newGroup("reading", in: app)
        let group = groupRow("reading", in: app)
        let id = String(group.identifier.dropFirst("groups.row.".count))
        tap(app.buttons["groups.done"])
        selectScope(id, in: app)
        XCTAssertTrue(app.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["library.addPDF"].isHittable)
        app.terminate()
        let restarted = launch(resume: true)
        assertLibraryHome(restarted)
        assertScope("all", named: "全部", in: restarted)
        tap(restarted.buttons["library.manageGroups"])
        XCTAssertTrue(groupRow("reading", in: restarted).identifier.hasSuffix(id))
    }

    private func fillName(_ field: XCUIElement, with name: String) {
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 6))
        // 书名与分组表单都自动聚焦，重复点按会唤起 iPad 的编辑菜单。
        let old = field.value as? String ?? ""
        let count = old == field.placeholderValue ? 0 : old.count
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + name)
        XCTAssertEqual(field.value as? String, name)
    }

    private func enterGroupName(_ name: String, in app: XCUIApplication) {
        let field = app.textFields["groups.name"]
        fillName(field, with: name)
        tap(app.buttons["groups.name.confirm"])
        XCTAssertTrue(field.waitForNonExistence(timeout: 6))
    }

    private func newGroup(_ name: String, in app: XCUIApplication) {
        tap(app.buttons["groups.new"])
        assertFormWindow("新建分组", in: app)
        enterGroupName(name, in: app)
    }

    private func groupRow(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let match = NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "groups.row.", name)
        let group = app.buttons.matching(match).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        return group
    }

    private func selectScope(_ id: String, in app: XCUIApplication) {
        if app.buttons["library.scope"].exists { tap(app.buttons["library.scope"]) }
        tap(app.buttons["library.scope." + id])
    }

    private func assertScope(_ id: String, named name: String, in app: XCUIApplication) {
        let menu = app.buttons["library.scope"]
        if menu.exists {
            XCTAssertTrue(menu.label.contains(name))
        } else {
            let button = app.buttons["library.scope." + id]
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 6))
            XCTAssertTrue(button.label.contains(name))
        }
    }

    private func rename(_ target: XCUIElement, to title: String, in app: XCUIApplication) {
        let bookID = target.identifier
        choose("重命名", on: target, in: app)
        let field = app.textFields["library.title"]
        fillName(field, with: title)
        tap(app.buttons["library.rename.save"])
        XCTAssertTrue(field.waitForNonExistence(timeout: 6))
        let renamed = NSPredicate(format: "identifier == %@ AND label CONTAINS %@", bookID, title)
        XCTAssertTrue(app.buttons.matching(renamed).firstMatch.waitForExistence(timeout: 6))
    }

    func testSearchFollowsDisplayTitleAndKeepsQueryWhileSwitchingGroups() {
        let app = launch()
        showLibrary(app)
        let older = row(app, "第二本样书", containing: "第 3 页")
        let olderID = older.identifier
        rename(older, to: "swift guide", in: app)
        choose("设置分组", on: row(app, "swift guide", containing: "第 3 页"), in: app)
        newGroup("read", in: app)
        tap(app.buttons["groups.save"])
        let selected = row(app, "swift guide", containing: "read")
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("GUIDE swi")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(selected.exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library.book.")).count, 1)
        selectScope("ungrouped", in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "GUIDE swi")
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons[olderID].exists)
        tap(app.buttons["library.searchAll"])
        XCTAssertEqual(row(app, "swift guide", containing: "read").identifier, olderID)
        tap(search)
        search.typeText("zzz")
        tap(app.buttons["library.clearSearch"])
        XCTAssertTrue(row(app, "滑动窗口", containing: "正在读").exists)
        XCTAssertTrue(app.buttons[olderID].exists)
    }

    func testMembershipDraftCancelsThenSavesMultipleGroupsAcrossRestart() {
        let app = launch()
        showLibrary(app)
        let book = row(app, "滑动窗口", containing: "正在读")
        choose("设置分组", on: book, in: app)
        newGroup("ai", in: app)
        tap(app.buttons["groups.cancel"])
        tap(app.buttons["library.manageGroups"])
        XCTAssertTrue(app.staticTexts["还没有分组"].waitForExistence(timeout: 6))
        tap(app.buttons["groups.done"])
        choose("设置分组", on: book, in: app)
        newGroup("ai", in: app)
        newGroup("read", in: app)
        tap(app.buttons["groups.save"])
        XCTAssertTrue(row(app, "滑动窗口", containing: "ai").label.contains("read"))
        app.terminate()

        let restarted = launch(resume: true)
        showLibrary(restarted)
        let restored = row(restarted, "滑动窗口", containing: "read")
        XCTAssertTrue(restored.label.contains("ai"))
        selectScope("ungrouped", in: restarted)
        XCTAssertTrue(restored.waitForNonExistence(timeout: 6))
        tap(row(restarted, "第二本样书", containing: "第 3 页"))
        waitForReader(restarted)
        assertPageNumber("3 / 4", in: restarted)
    }

    func testEditMembersRetainsHiddenSelectionAndDeletingFilteredGroupKeepsConversation() {
        let app = launch()
        tap(app.buttons["card.open"])
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        showLibrary(app)
        let first = row(app, "滑动窗口", containing: "正在读").identifier
        let other = row(app, "第二本样书", containing: "第 3 页")
        let second = other.identifier
        rename(other, to: "atlas", in: app)
        tap(app.buttons["library.manageGroups"])
        newGroup("ai", in: app)
        let group = groupRow("ai", in: app)
        let id = String(group.identifier.dropFirst("groups.row.".count))
        tap(app.buttons["groups.actions." + id])
        tap(app.buttons["重命名分组"])
        enterGroupName("ml", in: app)
        XCTAssertTrue(groupRow("ml", in: app).identifier.hasSuffix(id))
        tap(app.buttons["groups.done"])
        selectScope(id, in: app)
        tap(app.buttons["library.addBooks"])
        let member = first.replacingOccurrences(of: "library.book.", with: "groups.member.")
        tap(app.buttons[member])
        assertFormWindow("选择书籍", in: app)
        let search = app.textFields["groups.search"]
        tap(search)
        search.typeText("atla")
        XCTAssertTrue(app.buttons[member].waitForNonExistence(timeout: 6))
        tap(app.buttons[second.replacingOccurrences(of: "library.book.", with: "groups.member.")])
        tap(app.buttons["groups.save"])
        XCTAssertTrue(app.buttons[first].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons[second].exists)
        tap(app.buttons["library.manageGroups"])
        for action in ["取消", "删除分组"] {
            tap(app.buttons["groups.actions." + id])
            tap(app.buttons["删除分组"])
            let alert = app.alerts["删除分组「ml」？"]
            XCTAssertTrue(alert.waitForExistence(timeout: 6))
            let prompt = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "2 本书")).firstMatch
            XCTAssertTrue(prompt.label.contains("笔记都会保留"))
            tap(alert.buttons[action])
        }
        tap(app.buttons["groups.done"])
        assertScope("all", named: "全部", in: app)
        XCTAssertTrue(app.buttons[second].exists)
        tap(app.buttons[first])
        waitForReader(app)
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
    }

    func testGroupNameValidationAndDuplicateBookCodesRemainVisibleAfterFiltering() {
        let app = launch()
        showLibrary(app)
        rename(row(app, "滑动窗口", containing: "正在读"), to: "atlas", in: app)
        rename(row(app, "第二本样书", containing: "第 3 页"), to: "atlas", in: app)
        let current = row(app, "atlas", containing: "正在读")
        let code = String(current.identifier.dropFirst("library.book.".count).prefix(6)).uppercased()
        let memberID = current.identifier.replacingOccurrences(of: "library.book.", with: "groups.member.")
        XCTAssertTrue(current.label.contains(code))
        tap(app.buttons["library.manageGroups"])
        newGroup("ai", in: app)
        let group = groupRow("ai", in: app)
        let id = String(group.identifier.dropFirst("groups.row.".count))
        tap(app.buttons["groups.new"])
        fillName(app.textFields["groups.name"], with: "AI")
        XCTAssertFalse(app.buttons["groups.name.confirm"].isEnabled)
        tap(app.buttons["groups.name.cancel"])
        tap(group)
        tap(app.buttons[memberID])
        tap(app.buttons["groups.save"])
        tap(app.buttons["groups.done"])
        selectScope(id, in: app)
        XCTAssertTrue(row(app, "atlas", containing: code).label.contains("正在读"))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library.book.")).count, 1)
    }

    private func choose(_ action: String, on row: XCUIElement, in app: XCUIApplication) {
        let menuID = row.identifier.replacingOccurrences(of: "library.book.", with: "library.actions.")
        tap(app.buttons[menuID])
        tap(app.buttons[action])
    }

    func testRenamePrefillsAndValidatesThenSurvivesRestart() {
        let app = launch()
        showLibrary(app)
        let first = row(app, "滑动窗口", containing: "正在读")
        let identity = first.identifier
        choose("重命名", on: first, in: app)
        assertPage("重命名书籍", in: app)
        let field = app.textFields["library.title"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "滑动窗口")
        let save = app.buttons["library.rename.save"]
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
        XCTAssertLessThan(field.frame.maxY, app.keyboards.firstMatch.frame.minY)
        capture("Pages-Rename")
        fillName(field, with: "draft")
        tap(app.buttons["library.rename.cancel"])
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        choose("重命名", on: first, in: app)
        fillName(field, with: "A")
        tap(save)
        let changed = row(app, "A", containing: "正在读")
        XCTAssertEqual(changed.identifier, identity)
        let label = changed.label
        tap(changed)
        waitForReader(app)
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        app.terminate()
        let restarted = launch(resume: true)
        showLibrary(restarted)
        XCTAssertEqual(row(restarted, "A", containing: "正在读").label, label)
    }

    func testDeleteWarningCancelThenConfirmKeepsOpenConversation() {
        let app = launch()
        tap(app.buttons["card.open"])
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        showLibrary(app)
        let other = row(app, "第二本样书", containing: "第 3 页")
        choose("删除", on: other, in: app)
        let alert = app.alerts["删除《第二本样书》？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        let warning = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "无法撤销")).firstMatch
        XCTAssertTrue(warning.exists)
        for item in ["本机 PDF 副本", "分组归属", "阅读进度", "手动分章", "卡片", "对话", "草稿", "手写", "讲解草稿", "历次讲解", "录音", "录屏", "原始 PDF 不受影响"] {
            XCTAssertTrue(warning.label.contains(item), item)
        }
        tap(alert.buttons["取消"])
        XCTAssertTrue(other.exists)
        choose("删除", on: other, in: app)
        tap(alert.buttons["删除"])
        XCTAssertTrue(other.waitForNonExistence(timeout: 6))
        tap(row(app, "滑动窗口", containing: "正在读"))
        waitForReader(app)
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
    }

    func testDeleteCurrentStaysInLibraryThenLastBookLeavesEmptyLibrary() {
        let app = launch()
        showLibrary(app)
        let first = row(app, "滑动窗口", containing: "正在读")
        choose("删除", on: first, in: app)
        tap(app.alerts["删除《滑动窗口》？"].buttons["删除"])
        XCTAssertTrue(first.waitForNonExistence(timeout: 6))
        XCTAssertFalse(row(app, "第二本样书", containing: "第 3 页").label.contains("正在读"))
        assertLibraryHome(app)
        app.terminate()

        let restarted = launch(resume: true)
        assertLibraryHome(restarted)
        choose("删除", on: row(restarted, "第二本样书", containing: "第 3 页"), in: restarted)
        tap(restarted.alerts["删除《第二本样书》？"].buttons["删除"])
        XCTAssertTrue(restarted.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
        XCTAssertTrue(restarted.buttons["library.addPDF"].isHittable)
    }

    private func launch(resume: Bool = false, extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        return launch(resume ? "resume" : "fresh", extra: ["-vr-library"] + extra)
    }

    private func tap(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 6), file: file, line: line)
        button.tap()
    }

    private func showLibrary(_ app: XCUIApplication) {
        tap(app.buttons["library.open"])
        XCTAssertTrue(app.buttons["library.addPDF"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["library.resume"].exists)
        assertPage("书库", in: app)
    }

    private func assertLibraryHome(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["library.addPDF"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        assertPage("书库", in: app)
        XCTAssertEqual(app.buttons.matching(identifier: "library.addPDF").count, 1)
        XCTAssertFalse(app.buttons["book.open"].exists)
        XCTAssertFalse(app.buttons["library.import"].exists)
        XCTAssertFalse(app.buttons["library.resume"].exists)
        XCTAssertFalse(app.buttons["book.chapters"].exists)
    }

    private func row(_ app: XCUIApplication, _ title: String, containing detail: String) -> XCUIElement {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                    "library.book.", title, detail)
        let result = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6), "\(title) · \(detail)")
        return result
    }

    private func waitForReader(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["library.open"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["library.resume"].exists)
        XCTAssertTrue(app.buttons["book.chapters"].wait(for: \.isHittable, toEqual: true, timeout: 6))
    }

    func testSwitchPageOrderRestartAndReturnToOriginalCard() {
        let app = launch()
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        showLibrary(app)
        XCTAssertTrue(app.buttons["library.addPDF"].exists)
        let original = row(app, "滑动窗口", containing: "第 1 页 / 共 5 页")
        XCTAssertTrue(original.label.contains("正在读"))
        tap(row(app, "第二本样书", containing: "第 3 页 / 共 4 页"))
        waitForReader(app)
        assertPageNumber("3 / 4", in: app)
        XCTAssertFalse(app.buttons["card.sample"].exists)
        app.terminate()

        let restarted = launch(resume: true)
        assertPageNumber("3 / 4", in: restarted)
        showLibrary(restarted)
        let active = row(restarted, "第二本样书", containing: "正在读")
        let rows = restarted.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library.book."))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.firstMatch.identifier, active.identifier)
        tap(row(restarted, "滑动窗口", containing: "第 1 页 / 共 5 页"))
        waitForReader(restarted)
        XCTAssertTrue(restarted.buttons["card.sample"].waitForExistence(timeout: 6))
    }

    func testMatchingChapterRangesRestoreEachBooksOwnCardListPosition() {
        let app = launch(extra: ["-vr-prior-highlights"])
        let sample = app.buttons["card.sample"]
        XCTAssertTrue(sample.wait(for: \.isHittable, toEqual: true, timeout: 7))
        showLibrary(app)
        tap(row(app, "第二本样书", containing: "第 1 页 / 共 4 页"))
        waitForReader(app)
        XCTAssertTrue(app.buttons["card.open"].waitForExistence(timeout: 5))
        XCTAssertFalse(sample.exists)
        showLibrary(app)
        tap(row(app, "滑动窗口", containing: "第 1 页 / 共 5 页"))
        waitForReader(app)
        XCTAssertTrue(sample.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThan(sample.frame.minY - app.buttons["cards.close"].frame.maxY, 100)
    }

    func testMissingCopyDoesNotLoseCurrentConversation() {
        let app = launch(extra: ["-vr-missing-copy"])
        tap(app.buttons["card.open"])
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
        showLibrary(app)
        tap(row(app, "第二本样书", containing: "副本不可用"))
        let alert = app.alerts["无法打开"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        tap(alert.buttons["知道了"])
        tap(row(app, "滑动窗口", containing: "正在读"))
        waitForReader(app)
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 6))
    }

    func testInvalidRecordCanBeCancelledOrOpenedReadOnly() {
        let app = launch(extra: ["-vr-damaged-record"])
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        showLibrary(app)
        tap(row(app, "第二本样书", containing: "进度未知"))
        let alert = app.alerts["阅读记录无法恢复"]
        tap(alert.buttons["取消"])
        XCTAssertTrue(row(app, "滑动窗口", containing: "正在读").exists)
        tap(row(app, "第二本样书", containing: "进度未知"))
        tap(alert.buttons["只读打开"])
        waitForReader(app)
        XCTAssertTrue(app.staticTexts["阅读记录无法恢复 · 只读"].waitForExistence(timeout: 6))
    }

    /// 工具栏折叠成图标时仍有无障碍标签。另查文字宽度，空库大按钮还要容纳图标、间距和两侧留白。
    private func checkAction(_ id: String, title: String, in app: XCUIApplication,
                             large: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[id]
        XCTAssertEqual(button.label, title, file: file, line: line)
        let font = UIFont.preferredFont(forTextStyle: .body)
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        let extra = large ? 26 + 6 + font.pointSize * 2 : 0
        XCTAssertGreaterThanOrEqual(button.frame.width, width + extra, title, file: file, line: line)
    }

    func testEmptyLaunchShowsLibraryWithoutAnIntermediateWelcomePage() {
        let app = launch(extra: ["-vr-empty-library"])
        assertLibraryHome(app)
        XCTAssertTrue(app.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["library.open"].exists)
        capture("Pages-Empty")
        checkAction("library.addPDF", title: "导入 PDF", in: app, large: true)
    }

    func testSettingsAreInTheSidebarAndReturnToTheFilteredLibrary() {
        let app = launch(extra: ["-vr-cloud"])
        showLibrary(app)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
        tap(app.buttons["library.sort"])
        tap(app.buttons["library.sort.title"])
        let settings = app.buttons["library.settings"]
        XCTAssertLessThan(settings.frame.maxX, search.frame.minX)
        XCTAssertGreaterThan(settings.frame.minY, app.buttons["library.manageGroups"].frame.maxY)
        tap(settings)
        assertFormWindow("设置", in: app)
        XCTAssertTrue(app.textFields["cloud.root"].exists)
        XCTAssertTrue(app.textFields["cloud.model"].exists)
        XCTAssertTrue(app.secureTextFields["cloud.key"].exists)
        XCTAssertFalse(app.buttons["cloud.save"].isEnabled)
        XCTAssertTrue(app.staticTexts["cloud.localScope"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["cloud.localScope"].label.contains("草稿"))
        capture("Pages-Settings")
        tap(app.buttons["cloud.done"])
        assertPage("书库", in: app)
        XCTAssertEqual(search.value as? String, "missing")
        XCTAssertTrue(app.staticTexts["没有匹配的书"].waitForExistence(timeout: 6))
    }

    func testEmptyLibraryCanRevokeCloudAccessAndDeleteTheSavedKey() {
        let app = launch(extra: ["-vr-cloud", "-vr-empty-library"])
        assertLibraryHome(app)
        XCTAssertTrue(app.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
        let settings = app.buttons["library.settings"]
        tap(settings)
        assertFormWindow("设置", in: app)
        let receiver = app.staticTexts["cloud.receiver"]
        guard receiver.waitForExistence(timeout: 6), receiver.label.contains("books.invalid") else {
            return XCTFail("未进入隔离的云端测试配置")
        }
        let enable = app.buttons["cloud.enable"]
        if !enable.isHittable { app.swipeUp() }
        tap(enable)
        XCTAssertTrue(enable.waitForNonExistence(timeout: 6))
        tap(app.buttons["cloud.done"])

        tap(settings)
        let disable = app.buttons["cloud.disable"]
        XCTAssertTrue(disable.waitForExistence(timeout: 6))
        XCTAssertFalse(enable.exists)
        tap(disable)
        XCTAssertTrue(enable.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        let delete = app.buttons["cloud.delete"]
        for _ in 0..<4 where !delete.isHittable {
            app.swipeUp()
            _ = delete.wait(for: \.isHittable, toEqual: true, timeout: 1)
        }
        tap(delete)
        tap(app.buttons["删除密钥"])
        XCTAssertTrue(delete.waitForNonExistence(timeout: 6))
        tap(app.buttons["cloud.done"])

        tap(settings)
        XCTAssertTrue(enable.waitForExistence(timeout: 6))
        XCTAssertFalse(enable.isEnabled)
        tap(app.buttons["cloud.done"])
        assertLibraryHome(app)
    }

    func testPortraitReturnToBookKeepsThePageAndSidebarFitsBesideResults() {
        let app = launch()
        showLibrary(app)
        tap(row(app, "第二本样书", containing: "第 3 页"))
        waitForReader(app)
        assertPageNumber("3 / 4", in: app)
        let portraitWidth = app.frame.height
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.wait(for: \.frame.width, toEqual: portraitWidth, timeout: 6))
        showLibrary(app)
        let current = row(app, "第二本样书", containing: "正在读")
        XCTAssertTrue(current.label.contains("第 3 页"))
        if app.frame.width >= 800 {
            let all = app.buttons["library.scope.all"]
            XCTAssertTrue(all.isHittable)
            XCTAssertLessThan(all.frame.maxX, current.frame.minX)
        } else {
            XCTAssertTrue(app.buttons["library.scope"].isHittable)
        }
        let add = app.buttons["library.addPDF"]
        let select = app.buttons["library.select"]
        XCTAssertTrue(select.isHittable && add.isHittable)
        XCTAssertLessThan(select.frame.maxX, add.frame.minX)
        XCTAssertFalse(add.frame.intersects(app.segmentedControls["library.layout"].frame))
        capture("Pages-Portrait")
        tap(current)
        waitForReader(app)
        showLibrary(app)
        XCTAssertTrue(row(app, "第二本样书", containing: "正在读").label.contains("第 3 页"))
    }

    private func enterDraft(_ text: String, in app: XCUIApplication) {
        let draft = app.textFields["chat.draft"]
        tap(draft)
        // 真机录屏中，点到输入框时键盘仍在展开。等输入框移到软键盘上方再打字。
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
        XCTAssertLessThanOrEqual(draft.frame.maxY, keyboard.frame.minY)
        draft.typeText(text)
        XCTAssertEqual(draft.value as? String, text)
    }

    func testRetryDraftSaveFromLibraryAndReadItAfterRestart() {
        let app = launch(extra: ["-vr-fail-draft-once"])
        tap(app.buttons["card.open"])
        enterDraft("save this draft", in: app)
        showLibrary(app)
        let retry = app.buttons["reader.retry"]
        XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: 6))
        capture("Pages-Retry")
        tap(retry)
        XCTAssertTrue(retry.waitForNonExistence(timeout: 6))
        app.terminate()
        let restart = launch(resume: true)
        waitForReader(restart)
        tap(restart.buttons["card.open"])
        let saved = restart.textFields["chat.draft"]
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        XCTAssertEqual(saved.value as? String, "save this draft")
    }

    func testReturnFromReaderAndResumeInOneTapKeepsConversationAndSearch() {
        let app = launch()
        waitForReader(app)
        let entry = app.buttons["library.open"]
        XCTAssertLessThan(entry.frame.midX, app.buttons["book.chapters"].frame.midX)
        capture("Pages-Reader")
        tap(app.buttons["card.open"])
        enterDraft("stride 2", in: app)
        let draft = app.textFields["chat.draft"]
        tap(app.buttons["book.chapters"])
        tap(app.buttons["chapters.manage"])
        assertFormWindow("管理章节", in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
        tap(app.buttons["chapters.cancel"])
        XCTAssertTrue(draft.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(draft.value as? String, "stride 2")
        tap(draft)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6))
        showLibrary(app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
        let book = row(app, "滑动窗口", containing: "正在读")
        rename(book, to: "atlas", in: app)
        let search = app.textFields["library.search"]
        tap(search)
        search.typeText("atla")
        tap(row(app, "atlas", containing: "正在读"))
        waitForReader(app)
        XCTAssertTrue(draft.waitForExistence(timeout: 6))
        XCTAssertEqual(draft.value as? String, "stride 2")
        showLibrary(app)
        XCTAssertEqual(search.value as? String, "atla")
        XCTAssertTrue(row(app, "atlas", containing: "正在读").exists)
    }

    func testEmptyLibraryAtLargestTextSizeKeepsAddPDFAndSettingsReachable() {
        let app = launch(extra: ["-vr-empty-library", "-UIPreferredContentSizeCategoryName",
                                 "UICTContentSizeCategoryAccessibilityXXXL"])
        assertLibraryHome(app)
        let add = app.buttons["library.addPDF"]
        let settings = app.buttons["library.settings"]
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 6))
            XCTAssertTrue(settings.isHittable)
            XCTAssertEqual(settings.label, "设置")
            capture(orientation.isPortrait ? "Pages-Empty-Large-Portrait" : "Pages-Empty-Large")
            XCTAssertFalse(settings.frame.intersects(add.frame))
            for button in [settings, add] {
                XCTAssertTrue(button.isHittable)
                XCTAssertTrue(app.frame.contains(button.frame))
            }
        }
    }
}
