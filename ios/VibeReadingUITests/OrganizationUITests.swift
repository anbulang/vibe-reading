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

    func testReaderOnlyOpensOutputOnRequestAndRevealsOriginalCard() {
        let app = launch("fresh")
        XCTAssertTrue(app.buttons["reader.output"].waitForExistence(timeout: 8))
        tap("book.chapters", in: app)
        tap("organization.manual", in: app)
        XCTAssertTrue(app.buttons["reader.output"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["输出"].exists)
        tap("reader.output", in: app)
        assertPage("输出", in: app)
        tap("organization.card", in: app)
        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 5))
        tap("library.open", in: app)
        tap("library.output", in: app)
        assertPage("输出", in: app)
        tap("organization.original", in: app)
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 5))
    }

    func testOrganizationPermissionDoesNotAuthorizeConversation() {
        let app = launch("fresh", extra: ["-vr-cloud"])
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 8))
        tap("book.chapters", in: app)
        tap("reader.settings", in: app)
        assertPage("设置", in: app)
        tap("organization.enable", in: app)
        XCTAssertTrue(app.buttons["organization.disable"].exists)
        let supplements = app.switches["organization.supplements"]
        if !supplements.isHittable { app.swipeUp() }
        XCTAssertTrue(supplements.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(supplements.value as? String, "1")
        supplements.tap()
        XCTAssertEqual(supplements.value as? String, "0")
        XCTAssertTrue(app.buttons["organization.disable"].exists)
        app.swipeDown()
        XCTAssertTrue(app.buttons["cloud.enable"].exists)
        XCTAssertFalse(app.buttons["cloud.disable"].label == "仅在本机使用")
    }
}

extension OrganizationUITests {
    func testIsolatedAuthorizationThenManualOrganizationShowsGroundedResult() {
        let app = launch("fresh", extra: ["-vr-cloud"])
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 8))
        tap("book.chapters", in: app)
        tap("reader.settings", in: app)
        assertPage("设置", in: app)
        tap("organization.enable", in: app)
        tap("cloud.done", in: app)
        XCTAssertFalse(app.navigationBars["输出"].exists)
        tap("book.chapters", in: app)
        tap("organization.manual", in: app)
        let button = app.buttons["reader.output"]
        let ready = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "已整理", "部分整理")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: button)], timeout: 12), .completed)
        tap("reader.output", in: app)
        assertPage("输出", in: app)
        let title = app.staticTexts["示例整理 · 本章标记"].firstMatch
        for _ in 0..<4 where !title.exists { app.swipeUp() }
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        tap("organization.evidence", in: app)
        XCTAssertTrue(app.buttons["book.chapters"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["cloud.confirm"].exists)
    }
}
