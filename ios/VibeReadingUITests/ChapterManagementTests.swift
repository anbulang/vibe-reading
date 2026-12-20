import XCTest

@MainActor
final class ChapterManagementTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-vr-fixture", mode, "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        return app
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 6))
        element.tap()
    }

    private func manage(_ app: XCUIApplication) {
        tap(app.buttons["book.chapters"])
        tap(app.buttons["chapters.manage"])
        XCTAssertTrue(app.buttons["chapters.row.1"].waitForExistence(timeout: 4))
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
        let field = app.textFields["chapters.newTitle"]
        tap(field)
        field.typeText("Part B")
        tap(app.buttons["chapters.preview"])
        let row = app.buttons["chapters.row.2"]
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(row.label.contains("Part B"))
        XCTAssertTrue(row.label.contains("第 2 页"))
        XCTAssertTrue(row.label.contains("0 张卡片"))
        XCTAssertTrue(app.buttons["chapters.row.1"].label.contains("1 张卡片"))
    }

    func testCancelUndoAndSaveThenRestoreAfterRelaunch() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        manage(app)
        XCTAssertFalse(app.buttons["chapters.save"].isEnabled)
        previewSplit(app)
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

    func testRenameAndMoveStartUpdateMenuAndJumpToNewPage() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        manage(app)
        tap(app.buttons["chapters.row.3"])
        let title = app.textFields["chapters.title"]
        tap(title)
        title.typeText("Revised")
        let start = app.textFields["chapters.start"]
        tap(start)
        start.typeText(XCUIKeyboardKey.delete.rawValue + "1")
        XCTAssertFalse(app.buttons["chapters.preview"].isEnabled)
        start.typeText(XCUIKeyboardKey.delete.rawValue + "4")
        tap(app.buttons["chapters.preview"])
        XCTAssertTrue(app.buttons["chapters.row.4"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["chapters.row.1"].label.contains("第 1–3 页"))
        XCTAssertTrue(app.buttons["chapters.row.4"].label.contains("Revised"))
        save(app)
        tap(app.buttons["book.chapters"])
        let destination = app.buttons["chapters.jump.4"]
        XCTAssertTrue(destination.waitForExistence(timeout: 4))
        XCTAssertTrue(destination.label.contains("Revised"))
        tap(destination)
        XCTAssertTrue(app.staticTexts["4 / 5"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["card.sample"].waitForNonExistence(timeout: 3))
    }
}
