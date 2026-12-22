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

    func testTapCardLocatesPDFAndKeepsConversationExplicit() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 6))
        let row = app.otherElements["row.card.sample"]
        XCTAssertTrue(row.buttons["card.actions"].isHittable)
        XCTAssertFalse(row.buttons["card.source"].exists, "卡片正文已可定位原文，右上角不再显示重复入口")
        let excerpt = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(excerpt.waitForExistence(timeout: 3))
        let start = excerpt.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -170)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        let before = excerpt.frame.midY
        card.tap()
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCTAssertFalse(app.buttons["chat.back"].exists)
        XCTAssertTrue(excerpt.isHittable)
        XCTAssertGreaterThan(abs(excerpt.frame.midY - before), 10)
        app.buttons["card.open"].tap()
        XCTAssertTrue(app.buttons["chat.back"].waitForExistence(timeout: 3))
        app.buttons["chat.back"].tap()
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    func testTappingSameHighlightFindsCardAfterListScrollAndReopeningSidebar() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-prior-highlights"])
        let close = app.buttons["cards.close"]
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 6))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        let excerpt = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(excerpt.wait(for: \.isHittable, toEqual: true, timeout: 4))
        excerpt.tap()
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(card.isSelected)
        let menu = app.buttons["selection.mark"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertFalse(app.buttons["selection.delete"].exists)
        let middle = close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let from = middle.withOffset(CGVector(dx: -110, dy: app.frame.height * 0.7))
        from.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -110, dy: 70)),
                   withVelocity: .fast, thenHoldForDuration: 0.2)
        XCTAssertFalse(card.exists && card.isHittable)
        excerpt.tap()
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(card.isSelected)
        XCTAssertFalse(app.buttons["chat.back"].exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        rotateToPortrait(app)
        app.buttons["cards.toggle"].tap()
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(card.isSelected)
    }

    func testClosingExplicitConversationPreservesPDFLocation() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let open = app.buttons["card.open"]
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 6))
        let excerpt = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(excerpt.waitForExistence(timeout: 4))
        let before = excerpt.frame.midY
        open.tap()
        let back = app.buttons["chat.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        back.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 4))
        XCTAssertEqual(excerpt.frame.midY, before, accuracy: 2)
    }

    func testPortraitLongPressKeepsMarkMenuAndCardInView() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch("fresh")
        let close = app.buttons["cards.close"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        let excerpt = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(excerpt.wait(for: \.isHittable, toEqual: true, timeout: 4))
        excerpt.press(forDuration: 0.65)
        let delete = app.buttons["selection.delete"]
        XCTAssertTrue(delete.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(app.buttons["card.sample"].isHittable)
        XCTAssertGreaterThan(close.frame.minY, excerpt.frame.maxY)
        XCTAssertLessThan(delete.frame.maxY, close.frame.minY)
    }

    func testLongPressExistingHighlightDeletesCardAndUndoRestoresExplanation() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        app.buttons["card.open"].tap()
        let reply = app.staticTexts["chat.reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 4))
        let answer = reply.label
        app.buttons["chat.back"].tap()
        let excerpt = app.staticTexts["The targets are shifted by one token."].firstMatch
        XCTAssertTrue(excerpt.wait(for: \.isHittable, toEqual: true, timeout: 4))
        excerpt.press(forDuration: 0.65)
        let delete = app.buttons["selection.delete"]
        XCTAssertTrue(delete.wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertEqual(app.buttons["selection.mark"].value as? String, "极光紫")
        XCTAssertTrue(app.buttons["selection.explain"].isHittable)
        delete.tap()
        let undo = app.buttons["card.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertFalse(card.exists)
        XCTAssertFalse(delete.exists)
        excerpt.tap()
        XCTAssertFalse(app.buttons["selection.mark"].exists)
        undo.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        excerpt.tap()
        XCTAssertTrue(app.buttons["selection.mark"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["selection.mark"].value as? String, "极光紫")
        XCTAssertFalse(delete.exists)
        app.buttons["selection.explain"].tap()
        XCTAssertTrue(reply.waitForExistence(timeout: 3))
        XCTAssertEqual(reply.label, answer)
        XCTAssertEqual(app.staticTexts.matching(identifier: "chat.reply").count, 1)
    }


    func testCardListRestoresBySourceAfterInsertsAndRotation() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-prior-highlights"])
        let card = app.buttons["card.sample"]
        let close = app.buttons["cards.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 7))
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThan(card.frame.minY - close.frame.maxY, 100)
        app.otherElements["row.card.sample"].buttons["card.open"].tap()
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
        capture("Pages-CardPosition")
    }

    func testReopeningSidebarAfterRotationPreservesARealOffsetWithinTheCard() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-prior-highlights", "-vr-inset-card"])
        let row = app.otherElements["row.card.sample"]
        let close = app.buttons["cards.close"]
        let card = app.buttons["card.sample"]
        func checkInset() {
            XCTAssertTrue(close.waitForExistence(timeout: 6))
            XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 5))
            // 关闭按钮高 44，居中放在 64 点的栏中。保存时首卡有 32 点已滚出可见区。
            XCTAssertEqual(close.frame.maxY + 10 - row.frame.minY, 32, accuracy: 2)
        }
        checkInset()
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        rotateToPortrait(app)
        app.buttons["cards.toggle"].tap()
        checkInset()
        // 恢复只针对打开的瞬间。手动翻到后面的卡片后，不能再被拉回旧位置。
        let origin = close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let start = origin.withOffset(CGVector(dx: -110, dy: app.frame.height * 0.65))
        start.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: -110, dy: 90)),
                    withVelocity: .fast, thenHoldForDuration: 0.2)
        XCTAssertFalse(card.exists && card.isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        app.buttons["cards.toggle"].tap()
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        XCTAssertFalse(card.exists && card.isHittable)
    }

    func testEditCardAndUnmarkPreservesSourceAfterRelaunch() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let actions = app.buttons["card.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        actions.tap()
        app.buttons["编辑卡片"].tap()
        let title = app.textFields["card.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        assertPage("编辑卡片", in: app)
        capture("Pages-CardEditor")
        title.tap()
        title.typeText("Window")
        XCTAssertEqual(title.value as? String, "Window")
        let note = app.textViews["card.note"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(note.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThan(note.frame.midY, keyboard.frame.minY)
        note.tap()
        note.typeText("Step 2")
        XCTAssertEqual(note.value as? String, "Step 2")
        app.buttons["card.save"].tap()
        XCTAssertTrue(app.staticTexts["Window"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["card.sample"].label, "The targets are shifted by one token.")
        actions.tap()
        app.buttons["取消标记"].tap()
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["reader.saved"].waitForExistence(timeout: 5))
        app.terminate()
        let reopened = launch("resume")
        XCTAssertTrue(reopened.staticTexts["Window"].waitForExistence(timeout: 6))
        XCTAssertTrue(reopened.staticTexts["Step 2"].exists)
        XCTAssertEqual(reopened.buttons.matching(identifier: "card.open").count, 1)
        reopened.buttons["card.actions"].tap()
        XCTAssertTrue(reopened.buttons["重新标记"].waitForExistence(timeout: 4))
    }

    func testDeleteFromConversationIsImmediateAndUndoRestoresHistory() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        app.buttons["card.open"].tap()
        let reply = app.staticTexts["chat.reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        let text = reply.label
        app.buttons["chat.actions"].tap()
        app.buttons["删除卡片"].tap()
        let undo = app.buttons["card.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["还没有卡片"].exists)
        XCTAssertFalse(card.exists)
        XCTAssertFalse(app.buttons["chat.back"].exists)
        undo.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        app.buttons["card.open"].tap()
        XCTAssertTrue(reply.waitForExistence(timeout: 4))
        XCTAssertEqual(reply.label, text)
        XCTAssertEqual(app.staticTexts.matching(identifier: "chat.reply").count, 1)
    }

    func testCancelEditAndRecolorFromCardKeepsOriginalSelection() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let menu = app.buttons["card.actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["编辑卡片"].tap()
        let title = app.textFields["card.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        title.tap()
        title.typeText("Discard")
        XCTAssertEqual(title.value as? String, "Discard")
        app.buttons["card.cancel"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["Discard"].exists)
        menu.tap()
        app.buttons["标记颜色"].tap()
        app.buttons["绿色"].tap()
        menu.tap()
        app.buttons["调整选段"].tap()
        let mark = app.buttons["selection.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 4))
        XCTAssertEqual(mark.value as? String, "绿色")
        XCTAssertEqual(app.buttons["card.sample"].label, "The targets are shifted by one token.")
        XCTAssertEqual(app.buttons.matching(identifier: "card.open").count, 1)
    }

    func testRemarkExplainedCardThenDeleteFromListAndRelaunch() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        app.buttons["card.open"].tap()
        XCTAssertTrue(app.staticTexts["chat.reply"].firstMatch.waitForExistence(timeout: 4))
        app.buttons["chat.actions"].tap()
        app.buttons["取消标记"].tap()
        app.buttons["chat.back"].tap()
        let menu = app.buttons["card.actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 4))
        menu.tap()
        app.buttons["重新标记"].tap()
        menu.tap()
        app.buttons["调整选段"].tap()
        let mark = app.buttons["selection.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 4))
        XCTAssertEqual(mark.value as? String, "极光紫")
        XCTAssertEqual(app.buttons.matching(identifier: "card.open").count, 1)
        menu.tap()
        app.buttons["删除卡片"].tap()
        XCTAssertTrue(mark.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["card.undo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["还没有卡片"].exists)
        XCTAssertTrue(app.staticTexts["reader.saved"].waitForExistence(timeout: 4))
        app.terminate()
        let restored = launch("resume")
        XCTAssertTrue(restored.staticTexts["还没有卡片"].waitForExistence(timeout: 5))
        XCTAssertFalse(restored.buttons["card.sample"].exists)
        XCTAssertFalse(restored.buttons["card.undo"].exists)
    }

    func testCardDraftSurvivesRelaunch() {
        let app = launch("fresh")
        XCUIDevice.shared.orientation = .landscapeLeft
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        capture("02-cards")
        app.buttons["card.open"].tap()
        XCTAssertTrue(app.staticTexts["chat.local"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["chat.local"].label, "模拟解释")
        XCTAssertTrue(app.staticTexts["chat.reply"].firstMatch.waitForExistence(timeout: 4))
        capture("03-explanation")
        let draft = app.textFields["chat.draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 3))
        draft.tap()
        let text = "stride 2"
        draft.typeText(text)
        // 分开验证输入、写入和重开。系统键盘没有提交文字时，先报告输入失败。
        XCTAssertTrue(app.buttons["chat.send"].wait(for: \.isEnabled, toEqual: true, timeout: 3),
                      "输入后发送按钮仍不可用，尚未验证草稿恢复")
        XCTAssertEqual(draft.value as? String, text)
        app.buttons["chat.back"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["reader.saved"].waitForExistence(timeout: 4))
        app.terminate()

        let reopened = launch("resume")
        let restored = reopened.buttons["card.sample"]
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        reopened.buttons["card.open"].tap()
        let value = reopened.textFields["chat.draft"]
        XCTAssertTrue(value.waitForExistence(timeout: 4))
        XCTAssertEqual(value.value as? String, text)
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
        app.otherElements["row.card.sample"].buttons["card.open"].tap()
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
        let text = "步长是 2 呢？"
        box.typeText(text)
        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        XCTAssertEqual(box.value as? String, text, "发送前应能看到完整的追问")
        // 横屏真机上，辅助触控会贴着右边缘停在键盘上方，覆盖最右侧约 90 点。
        capture("12-follow-up-composer")
        XCTAssertGreaterThanOrEqual(app.frame.maxX - send.frame.maxX, 90)
        XCTAssertTrue(send.isHittable)
        send.tap()
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: false, timeout: 4),
                      "点击发送后输入栏仍有可发送的草稿")
        let question = app.staticTexts["chat.question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 4))
        XCTAssertEqual(question.label, text)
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
