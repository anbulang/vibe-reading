import XCTest
@testable import VibeReading

final class PageJumpTests: XCTestCase {
    private let book = Book(id: "jump", url: .temporaryDirectory, title: "样书", chapters: [], pageCount: 281)

    func testPhysicalPageNumberUsesOneBasedBounds() {
        XCTAssertEqual(book.pageIndex(for: "1"), 0)
        XCTAssertEqual(book.pageIndex(for: " ０２８１\n"), 280)
        XCTAssertNil(book.pageIndex(for: "0"))
        XCTAssertNil(book.pageIndex(for: "282"))
    }

    func testSinglePageAndEmptyBooksDoNotCreateAnInvalidRange() {
        let single = Book(id: "single", url: .temporaryDirectory, title: "单页", chapters: [], pageCount: 1)
        XCTAssertEqual(single.pageIndex(for: "１"), 0)
        XCTAssertNil(single.pageIndex(for: "2"))
        let empty = Book(id: "empty", url: .temporaryDirectory, title: "空", chapters: [], pageCount: 0)
        XCTAssertNil(empty.pageIndex(for: "1"))
    }

    func testInvalidInputNeverSilentlyJumpsToAnotherPage() {
        for input in ["", " ", "1.5", "1 2", "1\n2", "-1", "+2", "第3页", "０", "①", "²", "1e2",
                      String(repeating: "9", count: 64)] {
            XCTAssertNil(book.pageIndex(for: input), input)
        }
    }
}
