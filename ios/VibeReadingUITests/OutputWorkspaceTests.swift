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

    func testGuidedZoomAndMaterialsReturnToTheSameClueWithoutSavingAnEmptyDraft() {
        // 百分号、数字和空格由地区决定，本用例按简体中文地区核对缩放。
        let app = launch("fresh", extra: ["-vr-map", "-AppleLocale", "zh_CN"])
        let output = app.buttons["reader.output"]
        let ready = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "已整理", "部分整理")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: output)], timeout: 12), .completed)
        tap("reader.output", app)
        let scale = app.staticTexts["map.scale"]
        func clue(_ page: String) -> XCUIElement {
            let predicate = NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "output.clue", page)
            return app.buttons.matching(predicate).firstMatch
        }
        let first = clue("第 1 页")
        let second = clue("第 2 页")
        tap("map.fit", app)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 8))
        let overview = scale.label
        tap("output.next", app)
        tap("map.fit", app)
        tap("map.readable", app)
        XCTAssertTrue(scale.wait(for: \.label, toEqual: "100%", timeout: 5))
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 8))
        tap("map.zoomIn", app)
        XCTAssertTrue(scale.wait(for: \.label, toEqual: "125%", timeout: 5))
        tap("map.zoomOut", app)
        XCTAssertTrue(scale.wait(for: \.label, toEqual: "100%", timeout: 5))
        tap("map.fit", app)
        XCTAssertTrue(scale.wait(for: \.label, toEqual: overview, timeout: 5))
        tap("map.readable", app)
        tap("map.zoomIn", app)
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 8))
        let original = second.frame
        let canvas = app.descendants(matching: .any)["map.canvas"].firstMatch
        XCTAssertTrue(canvas.frame.contains(CGPoint(x: original.midX, y: original.midY)))

        tap("output.materials", app)
        XCTAssertTrue(app.buttons["map.index"].waitForExistence(timeout: 8))
        tap("map.outline", app)
        XCTAssertTrue(app.buttons["organization.card"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["map.readable"].exists)
        tap("map.diagram", app)
        XCTAssertTrue(app.buttons["map.card"].firstMatch.waitForExistence(timeout: 8))
        tap("output.return", app)
        XCTAssertTrue(scale.wait(for: \.label, toEqual: "125%", timeout: 8))
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertEqual(second.frame.midX, original.midX, accuracy: 2)
        XCTAssertEqual(second.frame.midY, original.midY, accuracy: 2)
        XCTAssertTrue(app.staticTexts["output.opening"].exists)
        XCTAssertFalse(app.buttons["output.finish"].isEnabled)
        XCTAssertFalse(app.staticTexts["output.save"].exists)
        tap("output.back", app)
        tap("reader.output", app)
        tap("map.fit", app)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertFalse(app.staticTexts["output.save"].exists)
    }

    func testDiscardingTheFirstDraftResetsGuideZoomWithTheBoard() {
        let app = launch("fresh", extra: ["-vr-map", "-AppleLocale", "zh_CN"])
        let output = app.buttons["reader.output"]
        let ready = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "已整理", "部分整理")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: output)], timeout: 12), .completed)
        tap("reader.output", app)
        let type = app.segmentedControls.buttons["键入"].firstMatch
        XCTAssertTrue(type.wait(for: \.isHittable, toEqual: true, timeout: 8))
        type.tap()
        let text = app.textViews["output.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        text.tap()
        text.typeText("first draft")
        tap("output.keyboard", app)
        tap("map.readable", app)
        tap("map.zoomIn", app)
        let scale = app.staticTexts["map.scale"]
        XCTAssertTrue(scale.wait(for: \.label, toEqual: "125%", timeout: 5))
        tap("output.more", app)
        tap("output.discard", app)
        tap("放弃草稿", app)
        XCTAssertTrue(app.staticTexts["output.opening"].waitForExistence(timeout: 8))
        XCTAssertTrue(scale.waitForExistence(timeout: 8))
        let fresh = NSPredicate(format: "label != %@ AND label ENDSWITH %@", "125%", "%")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: fresh, evaluatedWith: scale)], timeout: 8), .completed)
        XCTAssertFalse(app.buttons["output.finish"].isEnabled)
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
