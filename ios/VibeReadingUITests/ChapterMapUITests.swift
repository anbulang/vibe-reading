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
