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

    func testCardListFollowsSourceOnlyAcrossChapterBoundaries() throws {
        var book = Book(id: "test", url: .temporaryDirectory, title: "跨页",
                        chapters: [Chapter(title: "原章", pages: 0..<5)], pageCount: 5)
        XCTAssertEqual(book.pageForCardList(current: 0, source: 3, interaction: 1), 0)
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "后半章", firstPage: 2), at: 0)
        book.chapters = draft.chapters
        // 正在读第 1 页，选中了下方可见的第 2 页，选文和新建手写卡都应显示新章。
        XCTAssertEqual(book.pageForCardList(current: 0, source: 1), 1)
        // 给同章第 4 页的卡追加手写，页码跟随刚才圈选的第 2 页。
        XCTAssertEqual(book.pageForCardList(current: 0, source: 3, interaction: 1), 1)
        XCTAssertEqual(book.pageForCardList(current: 1, source: 3, interaction: 2), 1)
        // 附件与主来源跨章时，卡片仍归主来源。无效来源不能改变当前页。
        XCTAssertEqual(book.pageForCardList(current: 3, source: 0, interaction: 1), 0)
        XCTAssertEqual(book.pageForCardList(current: 0, source: 5, interaction: 1), 0)
    }
}
