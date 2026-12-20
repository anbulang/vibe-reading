import XCTest

@MainActor
final class LibraryJourneyTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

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
        let alert = app.alerts["重命名"]
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "滑动窗口")
        XCTAssertFalse(alert.buttons["保存"].isEnabled)
        tap(alert.buttons["取消"])
        choose("重命名", on: first, in: app)
        tap(field)
        field.typeText(XCUIKeyboardKey.delete.rawValue + "A")
        tap(alert.buttons["保存"])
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
        for item in ["本机 PDF 副本", "阅读进度", "手动分章", "卡片", "对话", "草稿", "手写", "原始 PDF 不受影响"] {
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
        tap(app.buttons["library.close"])
        XCTAssertTrue(app.buttons["book.open"].waitForExistence(timeout: 6))
        app.terminate()

        let restarted = launch(resume: true)
        XCTAssertTrue(restarted.buttons["book.open"].waitForExistence(timeout: 6))
        tap(restarted.buttons["library.open"])
        choose("删除", on: row(restarted, "第二本样书", containing: "第 3 页"), in: restarted)
        tap(restarted.alerts["删除《第二本样书》？"].buttons["删除"])
        XCTAssertTrue(restarted.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
        XCTAssertTrue(restarted.buttons["library.import"].isHittable)
    }

    private func launch(resume: Bool = false, extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-vr-fixture", resume ? "resume" : "fresh", "-AppleLanguages", "(zh-Hans)",
                               "-vr-library"] + extra
        app.launch()
        return app
    }

    private func tap(_ button: XCUIElement) {
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 6))
        button.tap()
    }

    private func showLibrary(_ app: XCUIApplication) {
        tap(app.buttons["book.chapters"])
        XCTAssertTrue(app.buttons["library.open"].waitForExistence(timeout: 6))
        tap(app.buttons["library.open"])
        XCTAssertTrue(app.buttons["library.close"].waitForExistence(timeout: 6))
    }

    private func row(_ app: XCUIApplication, _ title: String, containing detail: String) -> XCUIElement {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                    "library.book.", title, detail)
        let result = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6), "\(title) · \(detail)")
        return result
    }

    private func waitForReader(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["library.close"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["book.chapters"].wait(for: \.isHittable, toEqual: true, timeout: 6))
    }

    func testSwitchPageOrderRestartAndReturnToOriginalCard() {
        let app = launch()
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        showLibrary(app)
        XCTAssertTrue(app.buttons["library.import"].exists)
        let original = row(app, "滑动窗口", containing: "第 1 页 / 共 5 页")
        XCTAssertTrue(original.label.contains("正在读"))
        tap(row(app, "第二本样书", containing: "第 3 页 / 共 4 页"))
        waitForReader(app)
        XCTAssertTrue(app.staticTexts["3 / 4"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["card.sample"].exists)
        app.terminate()

        let restarted = launch(resume: true)
        XCTAssertTrue(restarted.staticTexts["3 / 4"].waitForExistence(timeout: 6))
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

    func testWelcomeAlwaysOffersLibraryAndEmptyStateOffersImport() {
        let app = launch(extra: ["-vr-empty-library"])
        tap(app.buttons["library.open"])
        XCTAssertTrue(app.staticTexts["书库还没有书"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["library.import"].isHittable)
        tap(app.buttons["library.close"])
        XCTAssertTrue(app.buttons["book.open"].wait(for: \.isHittable, toEqual: true, timeout: 6))
    }
}
