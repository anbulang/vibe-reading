import XCTest
@testable import VibeReading

final class LibrarySearchTests: LibraryTestCase {
    private let books = [
        ShelfBook(id: "one", title: "ＡＩ 与滑动窗口", pageCount: 12),
        ShelfBook(id: "two", title: "AI 资料", pageCount: 8),
        ShelfBook(id: "three", title: "窗口里的风景", pageCount: nil),
        ShelfBook(id: "four", title: "ＡＩ 与滑动窗口", pageCount: 4)
    ]

    func testMixedTitleTokensMatchInAnyOrder() {
        XCTAssertEqual(LibrarySearch("　窗口  ai \n").filter(books).map(\.id), ["one", "four"])
        XCTAssertEqual(LibrarySearch("ａｉ").filter(books).map(\.id), ["one", "two", "four"])
        XCTAssertEqual(LibrarySearch("滑动\tAI").filter(books).map(\.id), ["one", "four"])
        XCTAssertTrue(LibrarySearch("AI 风景").filter(books).isEmpty)
    }

    func testOnlyDisplayedTitlesMatchEvenForUnavailableOrDuplicateBooks() {
        XCTAssertEqual(LibrarySearch("窗口").filter(books).map(\.id), ["one", "three", "four"])
        XCTAssertEqual(LibrarySearch("风景").filter(books), [books[2]])
        XCTAssertTrue(LibrarySearch("three").filter(books).isEmpty)
        XCTAssertTrue(LibrarySearch("12").filter(books).isEmpty)
    }

    func testAccentsAndMixedWidthsMatchWithoutChangingTheDisplayedTitle() {
        let title = "Café 里的第３篇"
        let book = ShelfBook(id: "cafe", title: title, pageCount: 9)
        let result = LibrarySearch("３篇　ＣＡＦＥ").filter([book])
        XCTAssertEqual(result.map(\.title), [title])
        XCTAssertEqual(LibrarySearch("cafe 3篇").filter([book]), result)
    }

    func testBlankSearchRestoresOriginalOrderWithoutChangingBooks() {
        let query = LibrarySearch("  \t\n　")
        XCTAssertTrue(query.isEmpty)
        XCTAssertEqual(query.filter(books), books)
        XCTAssertEqual(LibrarySearch("").filter(books), books)
        XCTAssertTrue(LibrarySearch("AI").filter([]).isEmpty)
    }

    func testSearchUsesRenamedTitleWithoutTouchingProgressOrOrder() async throws {
        let library = BookLibrary(root: root)
        let first = try await library.importPDF(from: sample("旧文件名", pages: 3))
        let progress = try writeRecord(for: first, pageIndex: 1)
        let second = try await library.importPDF(from: sample("小册子", pages: 5))
        let original = try await library.shelf()
        let renamed = try await library.rename(original[1], to: "学习 Swift 第２版 📗")
        let before = try Data(contentsOf: marker)
        XCTAssertEqual(LibrarySearch("2版 swift 📗").filter(renamed).map(\.id), [first.id])
        XCTAssertTrue(LibrarySearch("旧文件名").filter(renamed).isEmpty)
        let current = try await library.current()
        XCTAssertEqual(current?.id, second.id)
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertEqual(try Data(contentsOf: recordURL(first)), progress)
    }
}
