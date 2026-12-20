import XCTest
@testable import VibeReading

final class LibraryLayoutTests: XCTestCase {
    func testGridAdaptsToTheAvailableWidthAndTextSize() {
        let grid = LibraryLayout.grid
        XCTAssertEqual(grid.columnCount(width: 500, minimum: 148), 3)
        XCTAssertEqual(grid.columnCount(width: 500, minimum: 190), 2)
        XCTAssertEqual(grid.columnCount(width: 500, minimum: 300), 1)
        XCTAssertEqual(grid.columnCount(width: 312, minimum: 148), 2)
        XCTAssertEqual(grid.columnCount(width: 311, minimum: 148), 1)
        XCTAssertEqual(grid.columnCount(width: 980, minimum: 148), 6)
    }

    func testListAlwaysHasOneColumnAndTinyOrTransientBoundsRemainUsable() {
        XCTAssertEqual(LibraryLayout.list.columnCount(width: 1194, minimum: 148), 1)
        for layout in LibraryLayout.allCases {
            for width: CGFloat in [-1, 0, 92, .nan, .infinity] {
                XCTAssertEqual(layout.columnCount(width: width, minimum: 148), 1)
            }
        }
    }

    func testFixturePreferenceCannotChangeAnotherLibraryOrThePersonalLibrary() {
        let sample = URL(fileURLWithPath: "/fixtures/one/Books", isDirectory: true)
        let second = URL(fileURLWithPath: "/fixtures/two/Books", isDirectory: true)
        let actual = LibraryLayout.preferenceKey(for: BookLibrary.defaultRoot)
        let first = LibraryLayout.preferenceKey(for: sample)
        var storage = [actual: "grid"]
        storage[first] = "list"
        XCTAssertNotEqual(first, actual)
        XCTAssertEqual(storage[LibraryLayout.preferenceKey(for: sample)], "list")
        XCTAssertNil(storage[LibraryLayout.preferenceKey(for: second)])
        XCTAssertEqual(storage[actual], "grid")
    }
}
