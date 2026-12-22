import XCTest
@testable import VibeReading

final class LibraryLayoutTests: XCTestCase {
    func testSidebarLeavesRoomForBooksAndCollapsesInSmallWindowsOrWithAccessibilityText() {
        for width: CGFloat in [820, 1194, 1366, 2400] {
            let sidebar = LibraryLayout.sidebarWidth(available: width, accessibility: false)
            XCTAssertGreaterThanOrEqual(sidebar, 210)
            XCTAssertLessThanOrEqual(sidebar, 300)
            XCTAssertGreaterThanOrEqual(width - sidebar, 560)
            XCTAssertEqual(LibraryLayout.sidebarWidth(available: width, accessibility: true), 0)
        }
        for width: CGFloat in [-1, 0, 390, 600, .nan, .infinity] {
            XCTAssertEqual(LibraryLayout.sidebarWidth(available: width, accessibility: false), 0)
        }
    }

    func testMenuSymbolFitsItsReservedTapTargetAtAccessibilitySizes() {
        XCTAssertEqual(LibraryLayout.menuTarget, 44)
        XCTAssertEqual(LibraryLayout.menuSymbol(scaled: 24), 24)
        for size: CGFloat in [30, 44, 54, 66, 85] {
            let symbol = LibraryLayout.menuSymbol(scaled: size)
            XCTAssertGreaterThanOrEqual(symbol, 24)
            XCTAssertLessThanOrEqual(symbol + 4, LibraryLayout.menuTarget)
        }
    }

    func testListMovesMenusAwayFromTheScreenEdgeWithoutCrowdingNarrowWindows() {
        for width: CGFloat in [575, 595, 920, 1194] {
            let margin = LibraryLayout.list.sideMargin(available: width)
            XCTAssertGreaterThanOrEqual(margin + LibraryLayout.listRowInset, 90)
            XCTAssertGreaterThanOrEqual(width - margin * 2, 410)
            XCTAssertEqual(LibraryLayout.grid.sideMargin(available: width), 20)
        }
        for width: CGFloat in [0, 320, 390, 450, .nan, .infinity] {
            XCTAssertEqual(LibraryLayout.list.sideMargin(available: width), 20)
        }
    }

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
