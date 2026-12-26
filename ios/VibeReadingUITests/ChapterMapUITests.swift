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
