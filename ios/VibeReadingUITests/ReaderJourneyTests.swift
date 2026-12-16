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
        XCUIDevice.shared.orientation = .portrait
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
        XCTAssertTrue(explain.isHittable)
        capture("07-selection")
        mark.tap()
        let actions = app.buttons.matching(identifier: "card.open")
        XCTAssertTrue(actions.element(boundBy: 1).waitForExistence(timeout: 4))
        body.tap()
        XCTAssertTrue(explain.waitForExistence(timeout: 3))
        explain.tap()
        let reply = app.staticTexts["chat.reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 4))
        XCTAssertEqual(reply.label, "此选段暂无模拟解释")
        app.buttons["chat.back"].tap()
        XCTAssertTrue(actions.element(boundBy: 1).waitForExistence(timeout: 4))
        XCTAssertEqual(actions.count, 2)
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
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(toggle.isHittable)
        capture("06-portrait")
    }
}
