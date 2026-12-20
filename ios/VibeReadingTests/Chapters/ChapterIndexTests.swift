import XCTest
@testable import VibeReading

final class ChapterIndexTests: XCTestCase {
    func testChapterEndExcludesNextChapter() {
        let chapters = ChapterIndex.make(pageCount: 281, entries: [
            .init(title: "Third", start: 63), .init(title: "Second", start: 24),
            .init(title: "duplicate", start: 24), .init(title: "bad", start: 281),
            .init(title: "negative", start: -1)
        ])
        XCTAssertEqual(chapters.map(\.pages), [0..<24, 24..<63, 63..<281])
        XCTAssertEqual(chapters.map(\.title), ["前置页", "Second", "Third"])
    }

    func testNoOutlineStillReadsAllPages() {
        let chapters = ChapterIndex.make(pageCount: 3, entries: [])
        XCTAssertEqual(chapters.first?.pages, 0..<3)
        XCTAssertEqual(chapters.first?.title, "未识别章节")
        XCTAssertTrue(ChapterIndex.make(pageCount: 0, entries: []).isEmpty)
    }
}
