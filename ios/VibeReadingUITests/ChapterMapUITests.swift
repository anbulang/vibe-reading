import XCTest

@MainActor
final class ChapterMapUITests: XCTestCase {
    func testReaderAndLibraryOpenTheSameCollapsibleMap() {
        let app = launch("fresh")
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8), id)
            button.tap()
        }

        XCTAssertTrue(app.buttons["card.sample"].waitForExistence(timeout: 8))
        tap("book.chapters")
        tap("organization.manual")
        let ready = NSPredicate(format: "value CONTAINS %@", "本机材料")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: app.buttons["reader.output"])],
                                    timeout: 12), .completed)
        tap("reader.output")
        tap("output.materials")
        let canvas = app.descendants(matching: .any)["map.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        tap("map.zoomIn")
        tap("map.zoomOut")
        tap("map.fit")
        tap("map.collapse")
        XCTAssertTrue(app.buttons["map.expand"].firstMatch.waitForExistence(timeout: 8))
        tap("map.expand")
        XCTAssertTrue(app.buttons["map.card"].firstMatch.waitForExistence(timeout: 8))
        tap("map.outline")
        tap("organization.card")
        XCTAssertTrue(app.buttons["card.sample"].wait(for: \.isSelected, toEqual: true, timeout: 8))
        tap("library.open")
        tap("library.output")
        tap("output.materials")
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        tap("map.readable")
        tap("map.card")
        XCTAssertTrue(app.buttons["map.source"].firstMatch.waitForExistence(timeout: 8))
    }
}

extension ChapterMapUITests {
    func testCardTitleAndNewThemeReachOutlineAndOriginalCard() {
        let app = launch("fresh")
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            for _ in 0..<5 where !button.wait(for: \.isHittable, toEqual: true, timeout: 2) {
                app.swipeUp()
            }
            XCTAssertTrue(button.isHittable, id)
            button.tap()
        }
        func enter(_ title: String, in id: String) {
            let field = app.textFields[id].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            field.tap()
            field.typeText(title)
            tap("map.save")
            XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        }

        tap("book.chapters")
        tap("organization.manual")
        let ready = NSPredicate(format: "value CONTAINS %@", "本机材料")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: app.buttons["reader.output"])],
                                    timeout: 12), .completed)
        tap("reader.output")
        tap("output.materials")
        tap("map.readable")
        tap("map.card")
        tap("map.rename")
        enter("Review 13", in: "card.title")
        tap("map.grouping")
        enter("Examples 13", in: "map.theme")
        tap("map.outline")
        let topic = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Examples 13")).firstMatch
        for _ in 0..<4 where !topic.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(topic.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Review 13"))
            .firstMatch.waitForExistence(timeout: 5))
        tap("organization.card")
        XCTAssertTrue(app.buttons["card.sample"].wait(for: \.isSelected, toEqual: true, timeout: 8))
    }
}

extension ChapterMapUITests {
    func testSameQuotationKeepsPersonalContrastAndAISupportAcrossLaunches() {
        func button(_ app: XCUIApplication, _ id: String, containing text: String) -> XCUIElement {
            let predicate = NSPredicate(format: "identifier == %@ AND label CONTAINS %@", id, text)
            return app.buttons.matching(predicate).firstMatch
        }
        func tap(_ element: XCUIElement, scrolling app: XCUIApplication? = nil) {
            if let app {
                for _ in 0..<5 where !element.wait(for: \.isHittable, toEqual: true, timeout: 1) {
                    app.swipeUp()
                }
            }
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 8), element.description)
            element.tap()
        }
        func index(_ mode: String) -> XCUIApplication {
            let app = launch(mode, extra: ["-vr-map"])
            let output = app.buttons["reader.output"]
            let ready = NSPredicate(format: "value CONTAINS %@ OR value CONTAINS %@", "已整理", "部分整理")
            XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: ready, evaluatedWith: output)], timeout: 12), .completed)
            tap(output)
            tap(app.buttons["output.materials"])
            tap(app.buttons["map.index"].firstMatch)
            XCTAssertTrue(button(app, "map.link", containing: "AI 建议 · 支持").waitForExistence(timeout: 8))
            return app
        }

        let app = index("fresh")
        tap(button(app, "map.endpoint", containing: "第 1 页"), scrolling: app)
        tap(app.buttons["map.connect"])
        tap(app.segmentedControls.buttons["对比"])
        tap(button(app, "map.destination", containing: "第 2 页"), scrolling: app)
        let save = app.buttons["map.save"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        tap(save)
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        XCTAssertTrue(button(app, "map.link", containing: "我的关系 · 对比").waitForExistence(timeout: 8))
        app.terminate()

        let reopened = index("resume")
        let contrast = button(reopened, "map.link", containing: "我的关系 · 对比")
        XCTAssertTrue(contrast.waitForExistence(timeout: 8))
        XCTAssertTrue(contrast.label.contains("甲 · 第 1 页"))
        XCTAssertTrue(contrast.label.contains("乙 · 第 2 页"))
        tap(contrast)
        tap(reopened.buttons["map.source"].firstMatch, scrolling: reopened)
        XCTAssertTrue(reopened.buttons["card.sample"].wait(for: \.isSelected, toEqual: true, timeout: 8))
    }
}
