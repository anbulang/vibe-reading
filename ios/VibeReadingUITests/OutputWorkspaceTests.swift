import XCTest

@MainActor
final class OutputWorkspaceTests: XCTestCase {
    private func tap(_ id: String, _ app: XCUIApplication) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), id)
        button.tap()
    }

    private func open(_ app: XCUIApplication) {
        tap("book.chapters", app)
        tap("organization.manual", app)
        let ready = NSPredicate(format: "value CONTAINS %@", "本机材料")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: app.buttons["reader.output"])],
                                    timeout: 12), .completed)
        tap("reader.output", app)
        assertPage("输出", in: app)
    }

    func testChapterOutputEntryAndEmptyVisit() {
        let app = launch("fresh")
        let page = app.buttons["reader.page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        let original = page.label
        open(app)
        XCTAssertTrue(app.staticTexts["output.opening"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["output.finish"].isEnabled)
        tap("output.materials", app)
        XCTAssertTrue(app.buttons["map.outline"].waitForExistence(timeout: 8))
        tap("output.return", app)
        tap("output.back", app)
        assertPageNumber(original, in: app)
        tap("library.open", app)
        tap("library.output", app)
        XCTAssertTrue(app.staticTexts["output.opening"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["output.supplement"].exists)
    }

    func testTypeResumeFinishAndRetell() {
        let app = launch("fresh")
        open(app)
        tap("output.mode", app)
        app.segmentedControls.buttons["键入"].firstMatch.tap()
        let text = app.textViews["output.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        text.tap()
        text.typeText("stride is two")
        tap("output.back", app)
        tap("reader.output", app)
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertEqual(text.value as? String, "stride is two")
        tap("output.finish", app)
        XCTAssertTrue(app.buttons["output.supplement"].waitForExistence(timeout: 8))
        tap("output.more", app)
        tap("output.retell", app)
        XCTAssertTrue(app.staticTexts["output.opening"].waitForExistence(timeout: 8))
        tap("output.back", app)
        tap("reader.output", app)
        tap("output.history", app)
        XCTAssertEqual(app.buttons.matching(identifier: "output.history.take").count, 1)
    }
}
