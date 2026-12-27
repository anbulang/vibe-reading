import XCTest

@MainActor
final class OrganizationUITests: XCTestCase {
    private func tap(_ id: String, in app: XCUIApplication) {
        let button = app.buttons[id].firstMatch
        for _ in 0..<5 where !button.wait(for: \.isHittable, toEqual: true, timeout: 1) {
            app.swipeUp()
        }
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), id)
        button.tap()
    }

    private func openSettingsFromLibrary(in app: XCUIApplication) {
        tap("library.open", in: app)
        tap("library.settings", in: app)
        assertFormWindow("设置", in: app)
    }

    private func resumeCurrentBook(in app: XCUIApplication) {
        tap("cloud.done", in: app)
        let current = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                       "library.book.", "正在读")).firstMatch
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 6))
        current.tap()
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 6))
    }

    func testReaderOnlyOpensOutputOnRequestAndRevealsOriginalCard() {
        let app = launch("fresh")
        let card = app.buttons["card.sample"]
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 8))
        tap("cards.toggle", in: app)
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        tap("book.chapters", in: app)
        tap("organization.manual", in: app)
        let local = NSPredicate(format: "value CONTAINS %@", "本机材料")
        let output = app.buttons["reader.output"]
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: local, evaluatedWith: output)], timeout: 12), .completed)
        XCTAssertFalse(card.exists)
        XCTAssertFalse(app.navigationBars["输出"].exists)
        tap("reader.output", in: app)
        assertPage("输出", in: app)
        tap("output.materials", in: app)
        tap("map.outline", in: app)
        tap("organization.card", in: app)
        XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 5))
        tap("library.open", in: app)
        tap("library.output", in: app)
        assertPage("输出", in: app)
        tap("output.materials", in: app)
        tap("map.outline", in: app)
        tap("organization.original", in: app)
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 5))
    }

    func testOrganizationPermissionDoesNotAuthorizeConversation() {
        let app = launch("fresh", extra: ["-vr-cloud"])
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 8))
        openSettingsFromLibrary(in: app)
        tap("organization.enable", in: app)
        XCTAssertTrue(app.buttons["organization.disable"].exists)
        let supplements = app.switches["organization.supplements"]
        if !supplements.isHittable { app.swipeUp() }
        XCTAssertTrue(supplements.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(supplements.value as? String, "1")
        supplements.tap()
        XCTAssertEqual(supplements.value as? String, "0")
        let disable = app.buttons["organization.disable"]
        for _ in 0..<4 where !disable.isHittable { app.swipeDown() }
        XCTAssertTrue(disable.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let enable = app.buttons["cloud.enable"]
        for _ in 0..<4 where !enable.isHittable { app.swipeDown() }
        XCTAssertTrue(enable.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(enable.isEnabled)
        // LabeledContent 可能把状态合并为整行的辅助功能值。
        let ready = NSPredicate(format: "(identifier == %@ OR label CONTAINS %@) AND (label CONTAINS %@ OR value == %@)",
                                "cloud.status", "AI 解释与追问", "待开启", "待开启")
        let status = app.descendants(matching: .any).matching(ready).firstMatch
        for _ in 0..<4 where !status.exists { app.swipeDown() }
        XCTAssertTrue(status.waitForExistence(timeout: 5))
    }
}

extension OrganizationUITests {
    func testRevokedFailedUploadShowsRecoveryAndNoLocalRetry() {
        let app = launch("fresh", extra: ["-vr-cloud", "-vr-fail-once"])
        let output = app.buttons["reader.output"]
        XCTAssertTrue(output.waitForExistence(timeout: 8))
        openSettingsFromLibrary(in: app)
        tap("organization.enable", in: app)
        resumeCurrentBook(in: app)
        tap("book.chapters", in: app)
        tap("organization.manual", in: app)
        let failed = NSPredicate(format: "value CONTAINS %@", "可重试")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: failed, evaluatedWith: output)], timeout: 12), .completed)

        openSettingsFromLibrary(in: app)
        tap("organization.disable", in: app)
        resumeCurrentBook(in: app)
        tap("book.chapters", in: app)
        XCTAssertTrue(app.buttons["organization.current"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["organization.manual"].exists)
        tap("organization.current", in: app)
        assertPage("输出", in: app)
        tap("output.materials", in: app)
        tap("map.outline", in: app)
        let message = app.staticTexts["organization.reauthorize"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(message.label.contains("本机材料已保留"))
        XCTAssertTrue(message.label.contains("手动重试"))
        XCTAssertFalse(app.buttons["organization.retry"].exists)
    }

    func testIsolatedAuthorizationThenManualOrganizationShowsGroundedResult() {
        let app = launch("fresh", extra: ["-vr-cloud"])
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 8))
        openSettingsFromLibrary(in: app)
        tap("organization.enable", in: app)
        resumeCurrentBook(in: app)
        XCTAssertFalse(app.navigationBars["输出"].exists)
        tap("book.chapters", in: app)
        tap("organization.manual", in: app)
        let button = app.buttons["reader.output"]
        let ready = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "已整理", "部分整理")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: button)], timeout: 12), .completed)
        tap("reader.output", in: app)
        assertPage("输出", in: app)
        tap("output.materials", in: app)
        tap("map.outline", in: app)
        let title = app.staticTexts["示例整理 · 本章标记"].firstMatch
        for _ in 0..<4 where !title.exists { app.swipeUp() }
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        tap("organization.evidence", in: app)
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["cloud.confirm"].exists)
    }
}
