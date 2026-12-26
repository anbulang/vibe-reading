import XCTest

@MainActor
final class ReaderJourneyTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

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
        XCTAssertEqual(delete.label, "删除标记")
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
        XCTAssertEqual(delete.label, "删除整卡")
        XCTAssertEqual(app.buttons["selection.mark"].value as? String, "极光紫")
        XCTAssertEqual(app.buttons["selection.explain"].label, "继续对话")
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
        let note = app.textViews["card.note"]
        // 自动键入标题时系统会切换输入法，等编辑页就位后点备注框内部。
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        XCTAssertEqual(title.value as? String, "Window")
        XCTAssertTrue(note.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertLessThan(note.frame.midY, keyboard.frame.minY)
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        note.typeText("Step 2")
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        XCTAssertEqual(note.value as? String, "Step 2")
        app.buttons["card.save"].tap()
        XCTAssertTrue(app.staticTexts["Window"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["card.sample"].label, "The targets are shifted by one token.")
        actions.tap()
        app.buttons["仅去掉高亮"].tap()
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
        app.buttons["删除整卡"].tap()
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
        // 键盘弹出时编辑面板会上移。等表单确认改动并完成布局后，只点一次取消。
        XCTAssertTrue(app.buttons["card.save"].wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertEqual(title.value as? String, "Discard")
        let cancel = app.buttons["card.cancel"]
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 4))
        cancel.tap()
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
        app.buttons["仅去掉高亮"].tap()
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
        app.buttons["删除整卡"].tap()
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
        XCTAssertTrue(app.buttons["chat.local"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["chat.local"].label, "离线模拟")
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

    private func cloudTap(_ identifier: String, in app: XCUIApplication) {
        let button = app.buttons[identifier]
        if identifier == "cloud.enable", app.navigationBars["设置"].waitForExistence(timeout: 4),
           !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 6), identifier)
        XCTAssertTrue(button.isEnabled, identifier)
        button.tap()
    }

    func testCloudConfigurationReturnsToConsentAndReferenceReturnsToSameCard() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-cloud", "-vr-no-key"])
        cloudTap("card.open", in: app)
        let confirm = app.buttons["cloud.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        assertPage("确认发送", in: app)
        XCTAssertFalse(confirm.isEnabled)
        XCTAssertTrue(app.staticTexts["cloud.selectionScope"].label.contains("整章"))
        XCTAssertTrue(app.staticTexts["cloud.localScope"].label.contains("笔迹"))
        XCTAssertTrue(app.buttons["cloud.configure"].label.contains("密钥"))
        cloudTap("cloud.configure", in: app)
        assertFormWindow("设置", in: app)
        XCTAssertFalse(app.buttons["cloud.enable"].exists)
        XCTAssertFalse(confirm.exists && confirm.isHittable)
        let model = app.textFields["cloud.model"]
        XCTAssertTrue(model.waitForExistence(timeout: 4))
        model.tap()
        model.typeText("123")
        let key = app.secureTextFields["cloud.key"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        XCTAssertTrue(key.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertLessThanOrEqual(key.frame.maxY, keyboard.frame.minY, "横屏输入模型时应能直接点下一行密钥")
        for name in ["服务地址", "模型名称", "API 密钥"] {
            let label = app.staticTexts[name]
            XCTAssertTrue(label.exists)
            XCTAssertGreaterThan(label.frame.width, 44, "设置必须显示字段名，不能只剩图标")
        }
        capture("settings-keyboard")
        key.tap()
        key.typeText("synthetic")
        cloudTap("cloud.save", in: app)
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        assertPage("确认发送", in: app)
        XCTAssertTrue(app.staticTexts["cloud.receiver"].label.contains("123"))
        XCTAssertFalse(app.staticTexts["chat.reply"].exists)
        cloudTap("cloud.confirm", in: app)
        XCTAssertTrue(app.staticTexts["chat.reply"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["chat.cloud"].exists)
        cloudTap("book.chapters", in: app)
        // iPad 的系统菜单可能不保留动态项标识，按样书中的完整章名点选。
        let chapter = app.cells.buttons["第二章  位置与步长"]
        XCTAssertTrue(chapter.wait(for: \.isHittable, toEqual: true, timeout: 4))
        chapter.tap()
        assertPageNumber("3 / 5", in: app)
        XCTAssertTrue(app.buttons["chat.citation.1"].label.contains("选段"))
        XCTAssertTrue(app.buttons["chat.citation.1"].label.contains("The targets are shifted by one token."))
        cloudTap("chat.citation.1", in: app)
        let quote = app.staticTexts["citation.quote"]
        XCTAssertTrue(quote.waitForExistence(timeout: 4))
        XCTAssertEqual(quote.label, "The targets are shifted by one token.")
        cloudTap("citation.locate", in: app)
        assertPageNumber("1 / 5", in: app)
        XCTAssertTrue(app.buttons["chat.back"].isHittable)
        cloudTap("chat.back", in: app)
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "card.open").count, 1)
    }

    func testInterruptedLocalCardOffersRetryAndExplicitCloudExplanation() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-cloud", "-vr-interrupted-local"])
        cloudTap("card.open", in: app)
        XCTAssertTrue(app.buttons["chat.retry"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["chat.local"].exists)
        XCTAssertFalse(app.staticTexts["chat.reply"].exists)
        cloudTap("chat.explain", in: app)
        cloudTap("cloud.cancel", in: app)
        XCTAssertTrue(app.buttons["chat.retry"].waitForExistence(timeout: 4))
        cloudTap("chat.explain", in: app)
        cloudTap("cloud.confirm", in: app)
        XCTAssertTrue(app.staticTexts["chat.reply"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["chat.cloud"].exists)
        XCTAssertEqual(app.textFields["chat.draft"].value as? String, "123")
        XCTAssertFalse(app.buttons["chat.retry"].exists)
    }

    func testDraftOnlyCardWaitsForExplicitExplanationAfterSeparateAuthorization() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-cloud"])
        cloudTap("card.open", in: app)
        cloudTap("cloud.cancel", in: app)
        let draft = app.textFields["chat.draft"]
        XCTAssertTrue(draft.wait(for: \.isHittable, toEqual: true, timeout: 4))
        draft.tap()
        draft.typeText("123")
        cloudTap("chat.back", in: app)
        cloudTap("library.open", in: app)
        cloudTap("library.settings", in: app)
        assertFormWindow("设置", in: app)
        XCTAssertTrue(app.staticTexts["cloud.selectionScope"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["cloud.selectionScope"].label.contains("整章"))
        cloudTap("cloud.enable", in: app)
        cloudTap("cloud.done", in: app)
        let current = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                       "library.book.", "正在读")).firstMatch
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 6))
        current.tap()
        cloudTap("card.open", in: app)
        XCTAssertTrue(app.buttons["chat.explain"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["chat.reply"].exists)
        XCTAssertEqual(draft.value as? String, "123")
        cloudTap("chat.explain", in: app)
        XCTAssertTrue(app.staticTexts["chat.reply"].waitForExistence(timeout: 6))
        XCTAssertEqual(draft.value as? String, "123")
        XCTAssertFalse(app.staticTexts["chat.question"].exists)
    }

    func testLocalCardKeepsDraftThroughSeparateAuthorizationAndExplicitSwitch() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-cloud"])
        cloudTap("card.open", in: app)
        cloudTap("cloud.local", in: app)
        XCTAssertTrue(app.staticTexts["chat.reply"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["chat.local"].exists)
        let draft = app.textFields["chat.draft"]
        draft.tap()
        draft.typeText("123")
        cloudTap("chat.local", in: app)
        assertFormWindow("设置", in: app)
        cloudTap("cloud.enable", in: app)
        cloudTap("cloud.done", in: app)
        XCTAssertTrue(app.buttons["chat.local"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts.matching(identifier: "chat.reply").count, 1)
        cloudTap("chat.explain", in: app)
        XCTAssertTrue(app.buttons["chat.citation.1"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts.matching(identifier: "chat.reply").count, 2)
        XCTAssertEqual(draft.value as? String, "123")
        cloudTap("chat.send", in: app)
        cloudTap("cloud.cancel", in: app)
        XCTAssertTrue(draft.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(draft.value as? String, "123")
        XCTAssertFalse(app.staticTexts["chat.question"].exists)
        cloudTap("chat.send", in: app)
        cloudTap("cloud.confirm", in: app)
        XCTAssertTrue(app.staticTexts["chat.question"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["chat.question"].label, "123")
    }

    func testDisableWhileWaitingKeepsDraftAndEnablingDoesNotRetry() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-cloud", "-vr-hold-reply"])
        cloudTap("card.open", in: app)
        cloudTap("cloud.confirm", in: app)
        XCTAssertTrue(app.buttons["chat.cloud"].waitForExistence(timeout: 6))
        cloudTap("chat.cloud", in: app)
        assertFormWindow("设置", in: app)
        cloudTap("cloud.disable", in: app)
        cloudTap("cloud.done", in: app)
        XCTAssertTrue(app.buttons["chat.closed"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["chat.reply"].exists)
        let draft = app.textFields["chat.draft"]
        draft.tap()
        draft.typeText("456")
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        cloudTap("chat.closed", in: app)
        cloudTap("cloud.enable", in: app)
        cloudTap("cloud.done", in: app)
        XCTAssertTrue(app.buttons["chat.retry"].waitForExistence(timeout: 4))
        XCTAssertEqual(draft.value as? String, "456")
        cloudTap("chat.abandon", in: app)
        XCTAssertTrue(app.buttons["chat.send"].wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertEqual(draft.value as? String, "456")
    }

    func testPortraitRetryAndCitationReturnPreserveDraftAndHistory() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch("fresh", extra: ["-vr-cloud", "-vr-fail-once"])
        cloudTap("card.open", in: app)
        cloudTap("cloud.confirm", in: app)
        XCTAssertTrue(app.buttons["chat.retry"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["chat.reply"].exists)
        cloudTap("chat.retry", in: app)
        let citation = app.buttons["chat.citation.1"]
        XCTAssertTrue(citation.wait(for: \.isHittable, toEqual: true, timeout: 6))
        let originalY = citation.frame.minY
        cloudTap("chat.citation.1", in: app)
        cloudTap("citation.close", in: app)
        XCTAssertTrue(citation.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(citation.frame.minY, originalY, accuracy: 3)
        let draft = app.textFields["chat.draft"]
        draft.tap()
        draft.typeText("789")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        cloudTap("chat.citation.1", in: app)
        cloudTap("citation.locate", in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        cloudTap("citation.return", in: app)
        XCTAssertTrue(citation.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(draft.value as? String, "789")
        XCTAssertEqual(app.staticTexts.matching(identifier: "chat.reply").count, 1)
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
        let saved = app.staticTexts["reader.notice"]
        XCTAssertTrue(saved.waitForExistence(timeout: 3))
        XCTAssertEqual(saved.label, "已存入本章卡片")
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
        XCTAssertEqual(reply.label, "本段暂无示例，标记已保留")
        app.buttons["chat.back"].tap()
        XCTAssertTrue(actions.element(boundBy: 1).waitForExistence(timeout: 4))
        XCTAssertEqual(actions.count, 2)
        body.tap()
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        XCTAssertEqual(mark.value as? String, "黄色")
        XCTAssertEqual(explain.label, "继续对话")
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

    private func longConversation(orientation: UIDeviceOrientation = .landscapeLeft) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = launch("fresh", extra: ["-vr-chat-history"])
        let open = app.buttons["card.open"]
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 5))
        open.tap()
        XCTAssertTrue(app.buttons["sample.reply"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        return app
    }

    private func historyStart(_ app: XCUIApplication) -> XCUIElement {
        let history = app.scrollViews["chat.history"]
        let first = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "历史解答 1 ·")).firstMatch
        let source = app.buttons["chat.source"]
        // 只露出页码下缘时系统也可能报告可点。再下拉一次，确认来源已停在顶部。
        for _ in 0..<5 where !source.isHittable { history.swipeDown(velocity: .fast) }
        history.swipeDown()
        XCTAssertTrue(history.frame.contains(app.buttons["chat.quote"].frame))
        XCTAssertTrue(history.frame.contains(source.frame))
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 4))
        return first
    }

    private func assertFirstAnswerReadable(_ first: XCUIElement, in app: XCUIApplication) {
        let excerpt = app.buttons["chat.excerpt"]
        XCTAssertTrue(excerpt.wait(for: \.isHittable, toEqual: true, timeout: 4))
        let history = app.scrollViews["chat.history"].frame
        let answer = first.frame
        XCTAssertFalse(answer.isEmpty)
        XCTAssertTrue(history.contains(answer), "输入时第一条回答 \(answer) 超出消息区 \(history)")
        // 键盘展开时，系统会把可选择文字报成不可点。实测长按会收起键盘，另测选字和拷贝菜单。
        XCTAssertTrue(app.scrollViews["chat.history"].isHittable)
        XCTAssertLessThanOrEqual(answer.maxY, app.textFields["chat.draft"].frame.minY)
        XCTAssertLessThanOrEqual(answer.maxY, app.keyboards.firstMatch.frame.minY)
        let source = app.buttons["chat.source"]
        XCTAssertTrue(source.isHittable)
        for button in [excerpt, source] {
            let frame = button.frame
            XCTAssertTrue(history.contains(frame))
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
            XCTAssertLessThanOrEqual(frame.maxY, answer.minY)
        }
        XCTAssertFalse(excerpt.frame.intersects(source.frame))
    }

    func testFirstAnswerCanBeSelectedWhileTypingInLandscape() {
        let app = longConversation()
        let first = historyStart(app)
        app.textFields["chat.draft"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        assertFirstAnswerReadable(first, in: app)
        let answer = first.frame
        let copy = app.menuItems.matching(NSPredicate(format: "label IN %@", ["拷贝", "复制", "Copy"])).firstMatch
        XCTAssertFalse(copy.exists)
        // 相对文字第一行按下，避开气泡内边距。用系统选字结果确认实际触摸能到达首条回答。
        let point = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: answer.minX + 42, dy: answer.minY + 27))
        point.press(forDuration: 1.2)
        XCTAssertTrue(copy.waitForExistence(timeout: 4))
        capture("first-answer-selection")
    }

    func testCompactExcerptExpandsInPlaceAndPageReturnsToSource() {
        let app = longConversation()
        let first = historyStart(app)
        let original = app.staticTexts["The targets are shifted by one token."].firstMatch
        let point = original.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        point.press(forDuration: 0.05, thenDragTo: point.withOffset(CGVector(dx: 0, dy: -170)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        let before = original.frame.midY
        let draft = app.textFields["chat.draft"]
        draft.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        capture("excerpt-focused")
        assertFirstAnswerReadable(first, in: app)
        let excerpt = app.buttons["chat.excerpt"]
        let full = app.buttons["chat.quote"]
        excerpt.tap()
        XCTAssertTrue(full.waitForExistence(timeout: 4))
        XCTAssertTrue(full.label.contains("The targets are shifted by one token."))
        XCTAssertTrue(keyboard.exists)
        capture("excerpt-open")
        excerpt.tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 4))
        assertFirstAnswerReadable(first, in: app)
        // 直接继续写，不重新点输入框。
        app.typeText("2")
        XCTAssertEqual(draft.value as? String, "2")
        // 真机注入字符时系统会短暂切换键盘。确认点到的是单行摘录里的页码。
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        XCTAssertTrue(excerpt.wait(for: \.isHittable, toEqual: true, timeout: 4))
        let page = app.buttons["chat.source"]
        XCTAssertTrue(page.wait(for: \.label, toEqual: "回到第 1 页原文", timeout: 4))
        page.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4))
        XCTAssertTrue(full.waitForExistence(timeout: 4))
        XCTAssertFalse(excerpt.exists)
        XCTAssertEqual(draft.value as? String, "2")
        XCTAssertGreaterThan(abs(original.frame.midY - before), 10)
    }

    private func assertReplyButtonClearOfHistory(_ app: XCUIApplication) {
        let badge = app.buttons["chat.newReply"]
        let history = app.scrollViews["chat.history"]
        XCTAssertTrue(badge.isHittable)
        XCTAssertTrue(history.exists)
        let button = badge.frame
        let viewport = history.frame
        XCTAssertFalse(viewport.isEmpty)
        XCTAssertFalse(viewport.intersects(button), "新回复按钮 \(button) 遮挡了消息区 \(viewport)")
        XCTAssertLessThanOrEqual(button.maxY, viewport.minY)
        let sidebar = CGRect(x: viewport.minX, y: app.frame.minY, width: viewport.width, height: app.frame.height)
        XCTAssertTrue(sidebar.contains(button))
        XCTAssertGreaterThanOrEqual(min(button.width, button.height), 44)
        for item in [app.buttons["chat.back"], app.buttons["chat.local"], app.buttons["chat.actions"]] {
            XCTAssertTrue(item.exists)
            XCTAssertTrue(sidebar.contains(item.frame))
            XCTAssertFalse(button.intersects(item.frame))
        }
    }

    func testNewReplyLeavesNarrowSidebarHistoryAndControlsVisible() {
        let app = longConversation(orientation: .portrait)
        let first = historyStart(app)
        let y = first.frame.minY
        app.buttons["sample.reply"].tap()
        let badge = app.buttons["chat.newReply"]
        XCTAssertTrue(badge.wait(for: \.isHittable, toEqual: true, timeout: 4))
        assertReplyButtonClearOfHistory(app)
        XCTAssertEqual(first.frame.minY, y, accuracy: 3)
        XCTAssertTrue(app.buttons["chat.back"].isHittable)
        XCTAssertFalse(app.buttons["cards.close"].exists, "对话下方的收起卡片按钮不应拦截菜单")
        let actions = app.buttons["chat.actions"]
        XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 4))
        capture("history-narrow-reply")
        actions.tap()
        let edit = app.buttons["编辑卡片"]
        XCTAssertTrue(edit.waitForExistence(timeout: 4))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.4)).tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 4))
        XCTAssertTrue(badge.isHittable)
        badge.tap()
        XCTAssertTrue(badge.waitForNonExistence(timeout: 3))
        let last = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "刚收到的章节说明")).firstMatch
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: 4))
        app.buttons["chat.back"].tap()
        XCTAssertTrue(app.buttons["cards.close"].wait(for: \.isHittable, toEqual: true, timeout: 4))
    }

    func testReadingHistoryDoesNotJumpOnReplyOrFocusAndBadgeReturnsToLatest() {
        let app = longConversation()
        let first = historyStart(app)
        let y = first.frame.minY
        app.buttons["sample.reply"].tap()
        let badge = app.buttons["chat.newReply"]
        XCTAssertTrue(badge.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(first.frame.minY, y, accuracy: 3)
        capture("history-new-reply")
        assertReplyButtonClearOfHistory(app)
        let draft = app.textFields["chat.draft"]
        draft.tap()
        draft.typeText("draft")
        // 等键盘与候选栏就位，再核对顶栏、消息区和输入栏的实际边界。
        XCTAssertTrue(app.buttons["chat.send"].wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertEqual(draft.value as? String, "draft")
        XCTAssertTrue(badge.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        XCTAssertLessThanOrEqual(draft.frame.maxY, app.keyboards.firstMatch.frame.minY)
        XCTAssertLessThanOrEqual(badge.frame.maxY, draft.frame.minY)
        XCTAssertTrue(app.buttons["chat.source"].isHittable)
        capture("history-with-draft")
        assertFirstAnswerReadable(first, in: app)
        assertReplyButtonClearOfHistory(app)
        badge.tap()
        XCTAssertTrue(badge.waitForNonExistence(timeout: 3))
        let last = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "刚收到的章节说明")).firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 4))
        let history = app.scrollViews["chat.history"]
        XCTAssertTrue(history.isHittable)
        let reply = last.frame
        XCTAssertFalse(reply.isEmpty)
        XCTAssertTrue(history.frame.contains(reply), "点击新回复后末条回答应完整显示在消息区")
        XCTAssertLessThanOrEqual(reply.maxY, draft.frame.minY)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertLessThanOrEqual(reply.maxY, app.keyboards.firstMatch.frame.minY)
        XCTAssertFalse(badge.exists)
        XCTAssertEqual(draft.value as? String, "draft")
        app.buttons["chat.back"].tap()
        XCTAssertTrue(app.staticTexts["有草稿"].exists || app.buttons["card.open"].label.contains("有草稿"))
    }

    func testHistoryFollowsAtEndAndOwnSendReturnsToLatest() {
        let app = longConversation()
        let lastQuestion = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "问题 14 ·")).firstMatch
        XCTAssertTrue(lastQuestion.wait(for: \.isHittable, toEqual: true, timeout: 4))
        app.buttons["sample.reply"].tap()
        let last = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "刚收到的章节说明")).firstMatch
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertFalse(app.buttons["chat.newReply"].exists)
        let first = historyStart(app)
        let draft = app.textFields["chat.draft"]
        draft.tap()
        let text = "步长是 2 呢？"
        draft.typeText(text)
        let send = app.buttons["chat.send"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        assertFirstAnswerReadable(first, in: app)
        XCTAssertEqual(draft.value as? String, text)
        XCTAssertTrue(send.isEnabled && send.isHittable)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY)
        send.tap()
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: false, timeout: 4))
        let newest = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "窗口向前移动两个位置")).firstMatch
        XCTAssertTrue(newest.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["chat.newReply"].exists)
    }

    func testNewReplyWhileTypingKeepsKeyboardAndReadingPosition() {
        let app = longConversation()
        let first = historyStart(app)
        let draft = app.textFields["chat.draft"]
        draft.tap()
        draft.typeText("stride 2")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
        XCTAssertEqual(draft.value as? String, "stride 2")
        assertFirstAnswerReadable(first, in: app)
        let source = app.buttons["chat.source"]
        XCTAssertTrue(source.wait(for: \.isHittable, toEqual: true, timeout: 4))
        let y = source.frame.minY
        app.buttons["sample.reply"].tap()
        XCTAssertTrue(app.buttons["chat.newReply"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        assertReplyButtonClearOfHistory(app)
        XCTAssertEqual(source.frame.minY, y, accuracy: 3)
        XCTAssertTrue(keyboard.exists)
        // 不再次点输入框，直接给当前焦点输入，防止漏掉收到回复时丢失焦点的回归。
        app.typeText("0")
        XCTAssertEqual(draft.value as? String, "stride 20")
        assertFirstAnswerReadable(first, in: app)
        XCTAssertTrue(app.buttons["chat.newReply"].isHittable)
        capture("history-reply-while-typing")
    }

    func testLassoCopiesOnceToLocatedCardAndOffersAnotherTarget() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: ["-vr-loop"])
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 6))
        card.tap()
        app.buttons["mode.write"].tap()
        let lasso = app.buttons["ink.lasso"]
        XCTAssertTrue(lasso.wait(for: \.isHittable, toEqual: true, timeout: 4))
        lasso.tap()
        let quick = app.buttons["attachment.quickCopy"]
        XCTAssertTrue(quick.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(app.staticTexts["已选 2 笔"].exists)
        XCTAssertTrue(quick.label.hasPrefix("复制到第 1 页 · The targets"))
        XCTAssertTrue(app.buttons["换一张"].isHittable)
        XCTAssertEqual(app.buttons["attachment.save"].label, "生成卡片")
        XCTAssertTrue(app.buttons["attachment.save"].isHittable)
        capture("quick-copy")
        quick.tap()
        XCTAssertTrue(quick.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 4))
        let attachments = app.buttons.matching(identifier: "attachment.actions")
        XCTAssertTrue(attachments.firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "card.open").count, 1)
        XCTAssertFalse(lasso.isSelected)
        lasso.tap()
        let choose = app.buttons["加入已有卡片"]
        XCTAssertTrue(choose.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertFalse(quick.exists)
        choose.tap()
        app.buttons["attachment.target"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["第 1 页 · The targets are shifted by one token."].exists)
        XCTAssertEqual(app.buttons["attachment.save"].label, "复制到这张卡")
        app.buttons["attachment.compare"].firstMatch.tap()
        XCTAssertEqual(app.buttons["attachment.save"].label, "替换这份手写")
        XCTAssertTrue(app.staticTexts["原附件"].exists)
        XCTAssertTrue(app.staticTexts["本次圈选"].exists)
        app.buttons["取消"].tap()
        XCTAssertTrue(choose.waitForNonExistence(timeout: 4))
        XCTAssertEqual(attachments.count, 1)
    }

    func testInkChoicesAppearUnderThePenButton() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let close = app.buttons["cards.close"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        app.buttons["mode.write"].tap()
        let pen = app.buttons["画笔"]
        let blue = app.buttons["蓝色"]
        XCTAssertTrue(blue.wait(for: \.isHittable, toEqual: true, timeout: 4))
        blue.tap()

        func choose(_ kind: String, current: String) {
            XCTAssertTrue(pen.wait(for: \.isHittable, toEqual: true, timeout: 4))
            let button = pen.frame
            pen.tap()
            let pencil = app.buttons["铅笔"]
            let ink = app.buttons["钢笔"]
            XCTAssertTrue(pencil.wait(for: \.isHittable, toEqual: true, timeout: 4))
            XCTAssertTrue(ink.isHittable)
            let choices = pencil.frame.union(ink.frame)
            print("INK_MENU", button, choices)
            XCTAssertGreaterThan(choices.minY, button.maxY)
            XCTAssertLessThan(choices.minY - button.maxY, 60)
            XCTAssertEqual(choices.midX, button.midX, accuracy: button.width / 2)
            XCTAssertTrue(app.frame.contains(choices))
            XCTAssertTrue(app.buttons[current].isSelected)
            app.buttons[kind].tap()
            XCTAssertTrue(ink.waitForNonExistence(timeout: 4))
            XCTAssertTrue(blue.isSelected)
        }

        choose("钢笔", current: "铅笔")
        let before = pen.frame
        let grip = pen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -44, dy: 0))
        grip.press(forDuration: 0.15, thenDragTo: grip.withOffset(CGVector(dx: 120, dy: 92)))
        XCTAssertGreaterThan(pen.frame.midX, before.midX + 60)
        XCTAssertGreaterThan(pen.frame.midY, before.midY + 40)
        app.buttons["橡皮"].tap()
        pen.tap()
        XCTAssertTrue(pen.isSelected)
        choose("铅笔", current: "钢笔")
        rotateToPortrait(app)
        choose("钢笔", current: "铅笔")
        // 贴近底边时仍能往下展开，不能翻到上方或挤出屏幕。
        let handle = pen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -44, dy: 0))
        handle.press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.975)))
        XCTAssertGreaterThan(pen.frame.midY, app.frame.height * 0.75)
        choose("铅笔", current: "钢笔")
        let bottom = pen.frame.midY
        let bottomGrip = pen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -44, dy: 0))
        bottomGrip.press(forDuration: 0.15, thenDragTo: bottomGrip.withOffset(CGVector(dx: 0, dy: -80)))
        XCTAssertEqual(pen.frame.midY, bottom - 80, accuracy: 10)
        XCTAssertFalse(app.buttons["selection.mark"].exists)
    }

    func testPortraitSidebarLeavesDraggedWritingToolsReachable() {
        let (app, _) = writingPage()
        rotateToPortrait(app)
        let pen = app.buttons["画笔"]
        let redo = app.buttons["重做"]
        let grip = pen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -44, dy: 0))
        grip.press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)))
        XCTAssertGreaterThan(redo.frame.midX, app.frame.width * 0.8)
        app.buttons["cards.toggle"].tap()
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertLessThanOrEqual(redo.frame.maxX, card.frame.minX)
        XCTAssertTrue(redo.isHittable)
        XCTAssertTrue(pen.isHittable)
        pen.tap()
        let pencil = app.buttons["铅笔"]
        let ink = app.buttons["钢笔"]
        XCTAssertTrue(ink.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(pencil.isHittable)
        XCTAssertGreaterThan(pencil.frame.minY, pen.frame.maxY)
        XCTAssertLessThanOrEqual(ink.frame.maxX, card.frame.minX)
        ink.tap()
        XCTAssertTrue(ink.waitForNonExistence(timeout: 4))
    }

    func testWritingFingerPressDoesNotCreateCardsOrOpenMarkedText() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh")
        let body = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A window moves along")).firstMatch
        let cards = app.buttons.matching(identifier: "card.open")
        let menu = app.buttons["selection.mark"]
        XCTAssertTrue(body.wait(for: \.isHittable, toEqual: true, timeout: 6))
        // 侧栏也有同文卡片，其他页也有这句话。只用本页正文正下方的标记。
        let excerpts = app.staticTexts.matching(NSPredicate(format: "label == %@", "The targets are shifted by one token."))
        let paragraph = body.frame
        let marked = try XCTUnwrap(excerpts.allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.minX < paragraph.maxX && $0.frame.midY > paragraph.maxY
        })
        XCTAssertEqual(cards.count, 1)
        app.buttons["mode.write"].tap()
        XCTAssertTrue(app.buttons["ink.lasso"].waitForExistence(timeout: 4))
        body.press(forDuration: 0.65)
        marked.tap()
        marked.press(forDuration: 0.65)
        XCTAssertFalse(menu.exists)
        XCTAssertFalse(app.buttons["selection.delete"].exists)
        XCTAssertFalse(app.buttons["chat.back"].exists)
        XCTAssertFalse(app.buttons["card.sample"].isSelected)
        XCTAssertEqual(cards.count, 1)
        // 对照同一段正文。切回选文后长按必须真的能存卡，排除触点只落在空白上。
        app.buttons["mode.select"].tap()
        XCTAssertTrue(app.buttons["ink.lasso"].waitForNonExistence(timeout: 4))
        body.press(forDuration: 0.65)
        XCTAssertTrue(menu.waitForExistence(timeout: 4))
        XCTAssertTrue(cards.element(boundBy: 1).waitForExistence(timeout: 4))
        XCTAssertEqual(cards.count, 2)
    }

    private func waitForFrame(of element: XCUIElement, matching condition: (CGRect) -> Bool,
                              file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        var frame = CGRect.zero
        repeat {
            if element.exists {
                frame = element.frame
                if !frame.isEmpty && condition(frame) { return }
            }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        XCTFail("手势后正文未到达预期位置或尺寸，最后读到 \(frame)", file: file, line: line)
    }

    private func writingPage(extra: [String] = []) -> (XCUIApplication, XCUIElement) {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("fresh", extra: extra)
        let close = app.buttons["cards.close"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        app.buttons["mode.write"].tap()
        let lasso = app.buttons["ink.lasso"]
        XCTAssertTrue(lasso.waitForExistence(timeout: 4))
        // 只跟踪第一页独有的段落。PDFKit 有时把它和下两行合成一段。
        let line = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A window moves along")).element
        XCTAssertTrue(line.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertGreaterThan(line.frame.width, 0)
        return (app, line)
    }

    private func dragParagraph(_ line: XCUIElement, by distance: CGFloat = -105) {
        let start = line.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    func testWideContactBeforePencilDoesNotMoveOrZoomThePage() async throws {
        // 仅改变接触半径，沿用正常手指对照组的真实拖动和双指手势。
        let (app, line) = writingPage(extra: ["-vr-wide-contact"])
        let initial = line.frame
        func assertStill(_ phase: String) {
            let frame = line.frame
            print("WIDE_CONTACT", phase, initial, frame)
            XCTAssertEqual(frame.width, initial.width, accuracy: 1)
            XCTAssertEqual(frame.midY, initial.midY, accuracy: 1)
            XCTAssertEqual(frame.midX, initial.midX, accuracy: 1)
        }
        dragParagraph(line)
        assertStill("pan")
        line.pinch(withScale: 2.5, velocity: 2)
        assertStill("pinch")
        line.doubleTap()
        assertStill("double tap")
        XCTAssertFalse(app.buttons["selection.mark"].exists)
        app.buttons["mode.select"].tap()
        XCTAssertTrue(app.buttons["ink.lasso"].waitForNonExistence(timeout: 4))
        dragParagraph(line)
        try await waitForFrame(of: line) { $0.midY < initial.midY - 50 }
    }

    func testWideThumbAndFingerCanPinchRepeatedlyAfterPalmLift() async throws {
        // 首个触点模拟宽拇指，第二个触点为普通手指。手势由设备的 PDFKit 处理。
        let (app, line) = writingPage(extra: ["-vr-wide-thumb"])
        let initial = line.frame
        dragParagraph(line)
        XCTAssertEqual(line.frame.midY, initial.midY, accuracy: 1, "单个宽接触不能拖走书页")
        for round in 1...3 {
            line.pinch(withScale: 2.5, velocity: 2)
            try await waitForFrame(of: line) { $0.width > initial.width * 1.2 }
            let enlarged = line.frame.width
            line.pinch(withScale: 0.25, velocity: -1)
            try await waitForFrame(of: line) { abs($0.width - initial.width) <= initial.width * 0.08 }
            print("THUMB_PINCH", round, initial.width, enlarged, line.frame.width)
        }
        XCTAssertTrue(app.buttons["ink.lasso"].exists)
        XCTAssertFalse(app.buttons["selection.mark"].exists)
    }

    func testSingleFingerScrollContinuesWhenContactBroadens() async throws {
        // 同一指先以正常大小滑动，途中指腹压实。与从一开始就贴掌的用例对照。
        let (app, line) = writingPage(extra: ["-vr-changing-contact"])
        let width = line.frame.width
        for step in 0..<10 {
            let before = line.frame.midY
            let direction: CGFloat = step.isMultiple(of: 2) ? -1 : 1
            dragParagraph(line, by: direction * 105)
            try await waitForFrame(of: line) { ($0.midY - before) * direction > 50 }
            let moved = line.frame
            print("CHANGING_CONTACT", step + 1, moved.midY - before)
            XCTAssertEqual(moved.width, width, accuracy: 1)
        }
        XCTAssertTrue(app.buttons["ink.lasso"].exists)
        XCTAssertFalse(app.buttons["selection.mark"].exists)
    }

    private func checkQuickReversal(extra: [String]) async throws {
        let (app, _) = writingPage(extra: extra + ["-vr-scroll-marker"])
        let marker = app.buttons["reader.page"]
        func position() throws -> Int {
            let value = (marker.value as? String)?.split(separator: ".").last
            return try XCTUnwrap(value.flatMap { Int($0) })
        }
        // 从自制页的第二章开始，避开第一章页首的回弹和第三章的文档末尾。
        app.buttons["book.chapters"].tap()
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "位置与步长")).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 4))
        chapter.tap()
        let line = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Keep the length fixed")).firstMatch
        XCTAssertTrue(line.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(marker.waitForExistence(timeout: 4))
        let initial = try position()
        XCTAssertGreaterThan(initial, 1400)
        let initialY = line.frame.midY
        dragParagraph(line, by: -160)
        try await waitForFrame(of: line) { $0.midY < initialY - 100 }
        var before = try position()
        XCTAssertGreaterThan(before, initial + 40)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        for step in 1...3 {
            XCTAssertGreaterThan(before, 100, "已接近书首，不能判断下一次下滑")
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 125)),
                        withVelocity: 1250, thenHoldForDuration: 0.2)
            let after = try position()
            print("QUICK_REVERSAL", step, before, after, before - after)
            XCTAssertGreaterThan(before - after, 25)
            before = after
        }
        XCTAssertTrue(app.buttons["ink.lasso"].exists)
        XCTAssertFalse(app.buttons["selection.mark"].exists)
    }

    func testQuickDownwardSwipesAfterScrollingUpInWritingMode() async throws {
        try await checkQuickReversal(extra: [])
    }

    func testQuickDownwardSwipesWhenTheFirstMovementBroadens() async throws {
        try await checkQuickReversal(extra: ["-vr-changing-contact"])
    }

    func testWritingFingerPanAndPinchMoveThePageWithoutSelectingText() async throws {
        let (app, line) = writingPage()
        let initial = line.frame
        dragParagraph(line)
        try await waitForFrame(of: line) { $0.midY < initial.midY - 50 }
        // 把两个触点都限制在纸面上，避免全窗口捏合从顶栏或浮动画笔栏开始。
        print("WRITING_PAN", app.frame, initial, line.frame)
        line.pinch(withScale: 2.5, velocity: 2)
        try await waitForFrame(of: line) { $0.width > initial.width * 1.2 }
        print("WRITING_ZOOM_IN", line.frame)
        line.pinch(withScale: 0.25, velocity: -1)
        try await waitForFrame(of: line) { abs($0.width - initial.width) <= initial.width * 0.08 }
        print("WRITING_ZOOM_OUT", line.frame)
        XCTAssertTrue(app.buttons["ink.lasso"].exists)
        XCTAssertFalse(app.buttons["selection.mark"].exists)
        XCTAssertFalse(app.buttons["cards.close"].exists)
        app.buttons["cards.toggle"].tap()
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
