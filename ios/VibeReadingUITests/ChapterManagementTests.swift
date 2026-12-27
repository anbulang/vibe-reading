import XCTest

@MainActor
final class ChapterManagementTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 6))
        element.tap()
    }

    private func focusForTyping(_ field: XCUIElement, in app: XCUIApplication) {
        tap(field)
        checkKeyboard(for: field, in: app)
    }

    private func checkKeyboard(for field: XCUIElement, in app: XCUIApplication) {
        // 等系统软键盘展开，确认输入框仍可点击且位于键盘上方。
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertLessThan(field.frame.maxY, keyboard.frame.minY)
    }

    private func manage(_ app: XCUIApplication) {
        tap(app.buttons["book.chapters"])
        tap(app.buttons["chapters.manage"])
        XCTAssertTrue(app.buttons["chapters.row.1"].waitForExistence(timeout: 4))
        assertFormWindow("管理章节", in: app)
    }

    private func save(_ app: XCUIApplication) {
        tap(app.buttons["chapters.save"])
        // 写入期间进度条会替换保存按钮，必须等整个管理页退出后才能重启应用。
        XCTAssertTrue(app.buttons["chapters.cancel"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["book.chapters"].wait(for: \.isHittable, toEqual: true, timeout: 6))
    }

    private func previewSplit(_ app: XCUIApplication) {
        tap(app.buttons["chapters.row.1"])
        tap(app.segmentedControls.buttons["拆分"])
        assertFormWindow("调整章节", in: app)
        let field = app.textFields["chapters.newTitle"]
        tap(field)
        field.typeText("Part B")
        checkKeyboard(for: field, in: app)
        XCTAssertEqual(field.value as? String, "Part B")
        tap(app.buttons["chapters.preview"])
        let row = app.buttons["chapters.row.2"]
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(row.label.contains("Part B"))
        XCTAssertTrue(row.label.contains("第 2 页"))
        XCTAssertTrue(row.label.contains("0 张卡片"))
        XCTAssertTrue(app.buttons["chapters.row.1"].label.contains("1 张卡片"))
    }

    func testDirectoryContainsOnlyChapterActionsAndOpensAForm() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        tap(app.buttons["book.chapters"])
        let manage = app.buttons["chapters.manage"]
        XCTAssertTrue(manage.waitForExistence(timeout: 6))
        XCTAssertTrue(app.cells.buttons["第二章  位置与步长"].exists)
        XCTAssertTrue(app.buttons["organization.current"].exists)
        XCTAssertTrue(app.buttons["organization.manual"].exists)
        XCTAssertFalse(app.buttons["reader.settings"].exists)
        XCTAssertFalse(app.cells.buttons["设置"].exists)
        XCTAssertFalse(app.buttons["打开其他 PDF"].exists)
        capture("Reader-Directory")
        tap(manage)
        assertFormWindow("管理章节", in: app)
        capture("Reader-ChapterWindow")
        tap(app.buttons["chapters.cancel"])
        assertPageNumber("1 / 5", in: app)
    }

    func testJumpRejectsInvalidPagesAndShowsTheSelectedChapterAndText() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        assertPageNumber("1 / 5", in: app)
        tap(app.buttons["reader.page"])
        let field = app.textFields["page.input"]
        let go = app.buttons["page.go"]
        checkKeyboard(for: field, in: app)
        XCTAssertTrue(go.waitForExistence(timeout: 6))
        XCTAssertFalse(go.isEnabled)
        XCTAssertGreaterThanOrEqual(app.buttons["page.cancel"].frame.height, 44)
        field.typeText("6")
        XCTAssertTrue(app.staticTexts["page.error"].waitForExistence(timeout: 4))
        XCTAssertFalse(go.isEnabled)
        field.typeText(XCUIKeyboardKey.delete.rawValue + "3")
        XCTAssertTrue(go.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(app.staticTexts["page.chapter"].label.contains("位置与步长"))
        XCTAssertLessThanOrEqual(go.frame.maxY, app.keyboards.firstMatch.frame.minY)
        capture("Reader-Jump")
        tap(go)
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        assertPageNumber("3 / 5", in: app)
        let text = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Keep the length fixed")).firstMatch
        XCTAssertTrue(text.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["card.sample"].exists)
        tap(app.buttons["reader.page"])
        checkKeyboard(for: field, in: app)
        field.typeText("1")
        tap(app.buttons["page.cancel"])
        XCTAssertTrue(field.waitForNonExistence(timeout: 6))
        assertPageNumber("3 / 5", in: app)
        XCTAssertTrue(text.isHittable)
    }

    func testJumpByReturnInPortraitPersistsAcrossRelaunch() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch("fresh")
        let page = app.buttons["reader.page"]
        let output = app.buttons["reader.output"]
        XCTAssertTrue(page.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(output.isHittable)
        XCTAssertLessThanOrEqual(page.frame.maxX, output.frame.minX)
        tap(page)
        let input = app.textFields["page.input"]
        checkKeyboard(for: input, in: app)
        input.typeText("5\n")
        XCTAssertTrue(input.waitForNonExistence(timeout: 6))
        assertPageNumber("5 / 5", in: app)
        tap(app.buttons["library.open"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                      "library.book.", "第 5 页")).firstMatch.waitForExistence(timeout: 6))
        app.terminate()
        let resumed = launch("resume")
        assertPageNumber("5 / 5", in: resumed)
    }

    func testCancelUndoAndSaveThenRestoreAfterRelaunch() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        XCTAssertTrue(app.launchArguments.contains("-vr-automation"), "分章测试不能覆盖手动样书的续读记录")
        manage(app)
        XCTAssertFalse(app.buttons["chapters.save"].isEnabled)
        capture("Pages-Chapters")
        previewSplit(app)
        capture("Pages-ChapterPreview")
        tap(app.buttons["chapters.undo"])
        XCTAssertTrue(app.buttons["chapters.row.2"].waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["chapters.save"].isEnabled)
        previewSplit(app)
        tap(app.buttons["chapters.cancel"])
        manage(app)
        XCTAssertFalse(app.buttons["chapters.row.2"].exists)
        previewSplit(app)
        save(app)
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 4))
        app.terminate()

        let next = launch("resume")
        XCTAssertTrue(next.launchArguments.contains("-vr-automation"), "只能重开自动化样书")
        manage(next)
        XCTAssertTrue(next.buttons["chapters.row.2"].label.contains("Part B"))
        tap(next.buttons["chapters.reset"])
        XCTAssertTrue(next.buttons["chapters.row.2"].waitForNonExistence(timeout: 3))
        save(next)
        manage(next)
        XCTAssertFalse(next.buttons["chapters.row.2"].exists)
        XCTAssertFalse(next.buttons["chapters.save"].isEnabled)
    }

    func testLastChapterCanMergeAndUndoInPortrait() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch("fresh")
        manage(app)
        tap(app.buttons["chapters.row.5"])
        XCTAssertFalse(app.segmentedControls.buttons["拆分"].exists)
        tap(app.segmentedControls.buttons["合并"])
        tap(app.buttons["chapters.preview"])
        XCTAssertTrue(app.buttons["chapters.row.5"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["chapters.row.3"].label.contains("第 3–5 页"))
        tap(app.buttons["chapters.undo"])
        XCTAssertTrue(app.buttons["chapters.row.5"].waitForExistence(timeout: 3))
        tap(app.buttons["chapters.cancel"])
    }

    func testSplitPageIsTappableAfterEnteringTitleInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        manage(app)
        // 先合成四页的一章，让拆分位置可以调整。
        tap(app.buttons["chapters.row.1"])
        tap(app.segmentedControls.buttons["合并"])
        tap(app.buttons["chapters.preview"])
        XCTAssertTrue(app.buttons["chapters.row.3"].waitForNonExistence(timeout: 4))
        tap(app.buttons["chapters.row.1"])
        tap(app.segmentedControls.buttons["拆分"])
        let title = app.textFields["chapters.newTitle"]
        focusForTyping(title, in: app)
        title.typeText("Part B")
        let page = app.textFields["chapters.splitPage"]
        tap(page)
        // 首次进入页码栏直接替换默认的 2，避免在光标后留下原数字。
        page.typeText("3")
        XCTAssertEqual(page.value as? String, "3")
        tap(app.buttons["chapters.preview"])
        let split = app.buttons["chapters.row.3"]
        XCTAssertTrue(split.waitForExistence(timeout: 4))
        XCTAssertTrue(split.label.contains("Part B"))
        XCTAssertTrue(split.label.contains("第 3–4 页"))
    }

    func testAccessibilityTextCanAdvanceFromChapterTitleToPageAndPreview() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        manage(app)
        let first = app.buttons["chapters.row.1"]
        let second = app.buttons["chapters.row.3"]
        let list = app.collectionViews["chapters.list"]
        // 第二章可能只露出一行且被底部工具栏覆盖。
        if !second.isHittable { list.swipeUp(velocity: .slow) }
        tap(second)
        let title = app.textFields["chapters.title"]
        focusForTyping(title, in: app)
        title.typeText("Next")
        title.typeText("\n")
        let page = app.textFields["chapters.start"]
        XCTAssertTrue(page.wait(for: \.isHittable, toEqual: true, timeout: 6))
        // 不再点击页码，确认「下一项」已把输入焦点交给它。
        app.typeText(XCUIKeyboardKey.delete.rawValue + "4")
        XCTAssertEqual(page.value as? String, "4")
        tap(app.buttons["chapters.preview"])
        XCTAssertTrue(app.navigationBars["章节预览"].waitForExistence(timeout: 4))
        list.swipeDown(velocity: .slow)
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertTrue(first.label.contains("第 1–3 页"))
        // 整页显示时一行可能放得下。空间不足时仍需完整换行，不能只核对辅助功能文案。
        let heading = app.staticTexts["sample"]
        let position = app.staticTexts["PDF 共 5 页 · 3 章 · 当前第 1 页"]
        let notice = app.staticTexts["预览中，保存后生效。原书和批注保持不变。"]
        XCTAssertTrue(heading.exists && position.exists && notice.exists)
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        for (item, style) in [(position, UIFont.TextStyle.subheadline), (notice, .footnote)] {
            let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
            let width = (item.label as NSString).size(withAttributes: [.font: font]).width
            if width > item.frame.width + 4 {
                XCTAssertGreaterThan(item.frame.height, heading.frame.height)
            } else {
                XCTAssertGreaterThanOrEqual(item.frame.height, font.lineHeight - 3)
            }
        }
        let moved = app.buttons["chapters.row.4"]
        if !moved.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(moved.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(moved.label.contains("Next"))
    }

    func testRenameAndMoveStartUpdateMenuAndJumpToNewPage() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        manage(app)
        tap(app.buttons["chapters.row.3"])
        let title = app.textFields["chapters.title"]
        focusForTyping(title, in: app)
        // 主动带上边界空白，验证预览和保存后的标题均按 ChapterDraft 的规则去掉首尾空白。
        title.typeText(" Revised ")
        let start = app.textFields["chapters.start"]
        tap(start)
        let editedTitle = try XCTUnwrap(title.value as? String).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(editedTitle.contains("Revised"))
        start.typeText(XCUIKeyboardKey.delete.rawValue + "1")
        XCTAssertEqual(start.value as? String, "1")
        XCTAssertFalse(app.buttons["chapters.preview"].isEnabled)
        start.typeText(XCUIKeyboardKey.delete.rawValue + "4")
        XCTAssertEqual(start.value as? String, "4")
        tap(app.buttons["chapters.preview"])
        XCTAssertTrue(app.buttons["chapters.row.4"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["chapters.row.1"].label.contains("第 1–3 页"))
        XCTAssertTrue(app.buttons["chapters.row.4"].label.contains(editedTitle))
        save(app)
        tap(app.buttons["book.chapters"])
        // iPad 系统菜单会为动态章节项保留完整标题，但可能丢弃自定义标识。
        let destination = app.cells.buttons[editedTitle]
        XCTAssertTrue(destination.waitForExistence(timeout: 4))
        XCTAssertEqual(destination.label, editedTitle)
        tap(destination)
        assertPageNumber("4 / 5", in: app)
        XCTAssertTrue(app.buttons["card.sample"].waitForNonExistence(timeout: 3))
    }
}
