import XCTest
@testable import VibeReading

final class LibrarySortTests: LibraryTestCase {
    private func item(_ id: String, _ title: String, _ time: TimeInterval? = nil, pinned: Bool = false) -> ShelfBook {
        ShelfBook(id: id, title: title, pageCount: 10, isPinned: pinned,
                  importedAt: time.map { Date(timeIntervalSince1970: $0) })
    }

    func testPinsFollowEachSortInBothDirections() {
        let books = [
            item("a", "读本 20", 100), item("b", "读本 30", 300, pinned: true),
            item("c", "读本 10", 100, pinned: true), item("d", "读本 30", 300),
            item("e", "读本 10", 200), item("f", "读本 20", 200, pinned: true)
        ]
        let catalog = LibraryCatalog(books: books)
        let cases: [(LibrarySort, [String])] = [
            (LibrarySort(.recent), ["b", "c", "f", "a", "d", "e"]),
            (LibrarySort(.recent, reversed: true), ["f", "c", "b", "e", "d", "a"]),
            (LibrarySort(.title), ["c", "f", "b", "e", "a", "d"]),
            (LibrarySort(.title, reversed: true), ["b", "f", "c", "d", "a", "e"]),
            (LibrarySort(.imported), ["b", "f", "c", "d", "e", "a"]),
            (LibrarySort(.imported, reversed: true), ["c", "f", "b", "a", "e", "d"])
        ]
        for (sort, expected) in cases {
            XCTAssertEqual(catalog.visible(in: .all, sort: sort).map(\.id), expected, sort.rawValue)
        }
        XCTAssertEqual(catalog.visible(in: .all).map(\.id), cases[0].1)
        XCTAssertEqual(catalog.books, books)
    }

    func testNameUsesNumericOrderAndCaseAndWidthInsensitiveTitles() {
        let catalog = LibraryCatalog(books: [
            item("c", "课本 10"), item("b", "课本 ２"), item("d", "课本 20"), item("a", "课本 1")
        ])
        XCTAssertEqual(catalog.visible(in: .all, sort: LibrarySort(.title)).map(\.id), ["a", "b", "c", "d"])
        let english = LibraryCatalog(books: [item("c", "ATLAS 10"), item("a", "ａｔｌａｓ 2"), item("b", "atlas 3")])
        XCTAssertEqual(english.visible(in: .all, sort: LibrarySort(.title)).map(\.id), ["a", "b", "c"])
    }

    func testEqualDatesAndTitlesStayStableAcrossReopeningAndUnknownDatesComeLastPerTier() {
        let books = [
            item("z", "读本", pinned: true), item("d", "读本", 1), item("x", "读本"),
            item("b", "读本", 2, pinned: true), item("a", "读本", 2, pinned: true), item("c", "读本", 1)
        ]
        for order in [books, Array(books.reversed())] {
            let catalog = LibraryCatalog(books: order)
            for reverse in [true, false] {
                for sort in [LibrarySort(.title, reversed: reverse), LibrarySort(.imported, reversed: reverse)] {
                    XCTAssertEqual(catalog.visible(in: .all, sort: sort).map(\.id), ["a", "b", "z", "c", "d", "x"])
                }
            }
        }
    }

    func testPinNeverEscapesSearchOrGroupAndCodesStillComeFromAllBooks() {
        let group = LibraryGroup(name: "课程", bookIDs: ["a", "b", "c", "d"])
        let catalog = LibraryCatalog(books: [
            item("a", "课本 3", 9), item("b", "课本 2", 7, pinned: true),
            item("c", "随笔", 12, pinned: true), item("d", "课本 1", 8),
            item("e", "课本 1", 10, pinned: true), item("f", "课本 7", 5)
        ], groups: [group])
        let search = LibrarySearch("课本")
        let matches = catalog.visible(in: .group(group.id), matching: search, sort: LibrarySort(.title))
        XCTAssertEqual(matches.map(\.id), ["b", "d", "a"])
        XCTAssertEqual(catalog.codes["d"], "D")
        XCTAssertEqual(catalog.codes["e"], "E")
        XCTAssertEqual(catalog.visible(in: .ungrouped, matching: search,
                                        sort: LibrarySort(.imported, reversed: true)).map(\.id), ["e", "f"])
        XCTAssertTrue(catalog.visible(in: .group(UUID()), sort: LibrarySort(.recent)).isEmpty)
        XCTAssertTrue(catalog.visible(in: .all, matching: LibrarySearch("不存在"), sort: LibrarySort(.title)).isEmpty)
    }

    func testSortPreferenceRoundTripsAllSixChoicesIndependentlyOfLayoutAndFixtures() {
        let root = BookLibrary.defaultRoot
        let one = URL(fileURLWithPath: "/fixtures/one/Books", isDirectory: true)
        let two = URL(fileURLWithPath: "/fixtures/two/Books", isDirectory: true)
        let keys = [root, one, two].flatMap { [LibrarySort.preferenceKey(for: $0), LibraryLayout.preferenceKey(for: $0)] }
        XCTAssertEqual(Set(keys).count, 6)
        XCTAssertEqual(LibraryLayout.preferenceKey(for: root), "vr.library.layout")
        XCTAssertEqual(LibraryLayout.preferenceKey(for: one), "vr.library.layout.one.Books")
        XCTAssertEqual(LibrarySort.preferenceKey(for: root), "vr.library.sort")
        XCTAssertEqual(LibrarySort(), LibrarySort(.recent))
        var stored = Set<String>()
        for field in LibrarySort.Field.allCases {
            for reverse in [true, false] {
                let choice = LibrarySort(field, reversed: reverse)
                XCTAssertEqual(LibrarySort(rawValue: choice.rawValue), choice)
                stored.insert(choice.rawValue)
            }
        }
        XCTAssertEqual(stored.count, 6)
        XCTAssertNil(LibrarySort(rawValue: ""))
        XCTAssertNil(LibrarySort(rawValue: "title.garbage"))
    }

    func testReadingUpdatesOnlyRecentOrderAndSortingNeverChangesTheStoredShelf() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("第 10 册", pages: 5))
        let b = try await library.importPDF(from: sample("第 2 册", pages: 8))
        let c = try await library.importPDF(from: sample("第 3 册", pages: 3))
        _ = try await library.open(id: a.id)
        let catalog = try await BookLibrary(root: root).catalog()
        let stored = try Data(contentsOf: marker)
        XCTAssertEqual(catalog.visible(in: .all).map(\.id), [a.id, c.id, b.id])
        XCTAssertEqual(catalog.visible(in: .all, sort: LibrarySort(.title)).map(\.id), [b.id, c.id, a.id])
        XCTAssertEqual(catalog.visible(in: .all, sort: LibrarySort(.imported)).map(\.id), [c.id, b.id, a.id])
        let current = try await library.current()
        XCTAssertEqual(current?.id, a.id)
        XCTAssertEqual(try Data(contentsOf: marker), stored)
    }
}
