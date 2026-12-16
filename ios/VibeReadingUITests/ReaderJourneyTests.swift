import XCTest

@MainActor
final class ReaderJourneyTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ mode: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-vr-fixture", mode, "-AppleLanguages", "(zh-Hans)"] + extra
        app.launch()
        return app
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func rotateToPortrait(_ app: XCUIApplication) {
        let portraitWidth = app.frame.height
        XCUIDevice.shared.orientation = .portrait
        // 方向通知会早于工具栏移到竖屏位置。等窗口和按钮都就位再点。
        XCTAssertTrue(app.wait(for: \.frame.width, toEqual: portraitWidth, timeout: 4))
        let toggle = app.buttons["cards.toggle"]
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(app.frame.contains(toggle.frame))
        XCTAssertGreaterThan(app.frame.height, app.frame.width)
    }

    func testCardListRestoresBySourceAfterInsertsAndRotation() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-prior-highlights"])
        let card = app.buttons["card.sample"]
        let close = app.buttons["cards.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 7))
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThan(card.frame.minY - close.frame.maxY, 100)
        card.tap()
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 3))
        app.buttons["chat.back"].tap()
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 4))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        rotateToPortrait(app)
        app.buttons["cards.toggle"].tap()
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertLessThan(card.frame.minY - close.frame.maxY, 100)
    }

    func testCardDraftSurvivesRelaunch() {
        let app = launch("fresh")
        XCUIDevice.shared.orientation = .landscapeLeft
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        capture("02-cards")
        card.tap()
        XCTAssertTrue(app.staticTexts["chat.local"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["chat.local"].label, "模拟解释")
        XCTAssertTrue(app.staticTexts["chat.reply"].firstMatch.waitForExistence(timeout: 4))
        capture("03-explanation")
        let draft = app.textFields["chat.draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 3))
        draft.tap()
        draft.typeText("stride 2")
        app.buttons["chat.back"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["reader.saved"].waitForExistence(timeout: 4))
        app.terminate()

        let reopened = launch("resume")
        let restored = reopened.buttons["card.sample"]
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        restored.tap()
        let value = reopened.textFields["chat.draft"]
        XCTAssertTrue(value.waitForExistence(timeout: 4))
        XCTAssertEqual(value.value as? String, "stride 2")
        XCTAssertEqual(reopened.staticTexts.matching(identifier: "chat.reply").count, 1)
        capture("04-restored")
    }

    func testFingerSelectThenExplainUsesTheSameCard() {
        let app = launch("fresh")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        // PDFKit 可能将相邻的多行合为一个辅助功能段落。
        let body = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A window moves along")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        body.press(forDuration: 0.65)
        let mark = app.buttons["selection.mark"]
        let explain = app.buttons["selection.explain"]
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        XCTAssertTrue(mark.isHittable)
        XCTAssertEqual(mark.label, "标记")
        XCTAssertEqual(mark.value as? String, "黄色")
        XCTAssertTrue(explain.isHittable)
        let actions = app.buttons.matching(identifier: "card.open")
        XCTAssertTrue(actions.element(boundBy: 1).waitForExistence(timeout: 4))
        capture("07-selection")
        explain.tap()
        let reply = app.staticTexts["chat.reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 4))
        XCTAssertEqual(reply.label, "此选段暂无模拟解释")
        app.buttons["chat.back"].tap()
        XCTAssertTrue(actions.element(boundBy: 1).waitForExistence(timeout: 4))
        XCTAssertEqual(actions.count, 2)
        body.tap()
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        XCTAssertEqual(mark.value as? String, "黄色")
        XCTAssertFalse(app.images["card.explained"].exists)
    }

    func testAdjustingSelectionExtendsTheCardInPlace() {
        let app = launch("fresh")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        let body = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A window moves along")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        // 自制 PDF 的首行有时和后两行组成一个辅助功能段落。
        let paragraph = body.label.contains("Each move")
        let first = body.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: paragraph ? 0.13 : 0.5))
        first.press(forDuration: 0.65)
        let mark = app.buttons["selection.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        let quotes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'card.' AND label BEGINSWITH 'A'"))
        let quote = quotes.firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 3))
        let id = quote.identifier
        XCTAssertEqual(quote.label, "A")
        let end = first.withOffset(CGVector(dx: 11, dy: 14))
        let last = body.coordinate(withNormalizedOffset: CGVector(dx: paragraph ? 0.9 : 0.995,
                                                                 dy: paragraph ? 0.13 : 0.5))
        end.press(forDuration: 0.2, thenDragTo: last)
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        capture("09-adjusted")
        XCTAssertEqual(app.buttons[id].label, "A window moves along a sequence of tokens.")
        XCTAssertEqual(app.buttons.matching(identifier: "card.open").count, 2)
        XCTAssertEqual(mark.value as? String, "黄色")

        // 同页并列已解释的旧卡和刚保存的普通标记。
        app.buttons["card.sample"].tap()
        XCTAssertTrue(app.staticTexts["chat.reply"].firstMatch.waitForExistence(timeout: 4))
        app.buttons["chat.back"].tap()
        let explained = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(explained.waitForExistence(timeout: 3))
        explained.tap()
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        XCTAssertEqual(mark.value as? String, "极光紫")
        capture("11-aurora")
    }

    func testHighlightPaletteRecolorsAndRemovesWithoutOpeningSidebar() {
        let app = launch("fresh")
        XCUIDevice.shared.orientation = .landscapeLeft
        let close = app.buttons["cards.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        let body = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A window moves along")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        body.press(forDuration: 0.65)
        let mark = app.buttons["selection.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        XCTAssertEqual(mark.value as? String, "黄色")
        XCTAssertFalse(close.exists)
        mark.tap()
        let green = app.buttons["绿色"]
        XCTAssertTrue(green.waitForExistence(timeout: 3))
        capture("10-colors")
        green.tap()
        XCTAssertEqual(mark.value as? String, "绿色")
        XCTAssertTrue(app.buttons["selection.explain"].isHittable)
        mark.tap()
        let undo = app.buttons["取消标记"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(mark.waitForNonExistence(timeout: 3))
        XCTAssertFalse(close.exists)
        app.buttons["cards.toggle"].tap()
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "card.open").count, 1)
    }

    func testKnownFollowUpInExistingHighlight() {
        let app = launch("fresh")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        let body = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 4))
        body.tap()
        let explain = app.buttons["selection.explain"]
        XCTAssertTrue(explain.waitForExistence(timeout: 3))
        explain.tap()
        let box = app.textFields["chat.draft"]
        XCTAssertTrue(box.waitForExistence(timeout: 4))
        box.tap()
        box.typeText("步长是 2 呢？")
        app.buttons["chat.send"].tap()
        let reply = app.staticTexts.matching(identifier: "chat.reply").element(boundBy: 1)
        XCTAssertTrue(reply.waitForExistence(timeout: 4))
        XCTAssertTrue(reply.label.contains("移动两个位置"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertTrue(body.isHittable)
        capture("08-follow-up")
        app.buttons["chat.back"].tap()
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "card.open").count, 1)
        body.tap()
        let mark = app.buttons["selection.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        XCTAssertEqual(mark.value as? String, "极光紫")
        XCTAssertTrue(app.images["card.explained"].exists)
    }

    func testReaderAndWritingTools() {
        let app = launch("fresh")
        XCUIDevice.shared.orientation = .landscapeLeft
        let toggle = app.buttons["cards.toggle"]
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 6))
        toggle.tap()
        XCTAssertTrue(app.buttons["card.sample"].waitForNonExistence(timeout: 3))
        capture("01-reader")
        app.buttons["mode.write"].tap()
        let lasso = app.buttons["ink.lasso"]
        XCTAssertTrue(lasso.waitForExistence(timeout: 4))
        capture("05-writing")
        lasso.tap()
        XCTAssertTrue(lasso.isSelected)
        lasso.tap()
        XCTAssertFalse(lasso.isSelected)
        app.buttons["mode.select"].tap()
        XCTAssertTrue(lasso.waitForNonExistence(timeout: 3))
        rotateToPortrait(app)
        let excerpt = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(excerpt.wait(for: \.isHittable, toEqual: true, timeout: 4))
        capture("06-portrait")
        excerpt.tap()
        let mark = app.buttons["selection.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        XCTAssertEqual(mark.value as? String, "黄色")
    }
}
