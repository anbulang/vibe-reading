import XCTest
@testable import VibeReading

final class ChapterFormTests: XCTestCase {
    private func makeDraft() -> ChapterDraft {
        let chapters = [Chapter(title: "一", pages: 0..<2), Chapter(title: "二", pages: 2..<7),
                        Chapter(title: "三", pages: 7..<8)]
        return ChapterDraft(book: Book(id: "input", url: .temporaryDirectory, title: "书",
                                       chapters: chapters, pageCount: 8))
    }

    func testSplitDefaultsToReadingPageAndKeepsTypedTitleIndependent() throws {
        let draft = makeDraft()
        var form = try XCTUnwrap(ChapterForm(draft: draft, index: 1, readingPageIndex: 5))
        XCTAssertNil(form.preview)
        form.title = "修改中的标题"
        form.mode = .split
        XCTAssertEqual(form.splitPage, "6")
        XCTAssertNil(form.preview)
        form.splitTitle = " 后半章 "
        let preview = try XCTUnwrap(form.preview)
        XCTAssertEqual(preview.chapters.map(\.title), ["一", "二", "后半章", "三"])
        XCTAssertEqual(preview.chapters.map(\.pages), [0..<2, 2..<5, 5..<7, 7..<8])
        XCTAssertFalse(draft.hasChanges)
        form.mode = .edit
        XCTAssertEqual(form.preview?.chapters[1].title, "修改中的标题")
    }

    func testInvalidPageAndBlankNameNeverGiveAnApplicablePreview() throws {
        var form = try XCTUnwrap(ChapterForm(draft: makeDraft(), index: 1, readingPageIndex: 7))
        XCTAssertEqual(form.splitPage, "4")
        form.title = " "
        form.startPage = "4"
        XCTAssertNil(form.preview)
        form.title = "改"
        for text in ["", "1", "0", "-1", "8", "2.5", "第3页", "999999999999999999999999999"] {
            form.startPage = text
            XCTAssertNil(form.preview, text)
        }
        form.startPage = " ２ "
        XCTAssertEqual(form.preview?.chapters[1].pages, 1..<7)
        form.mode = .split
        form.splitTitle = "另一章"
        form.splitPage = "3"
        XCTAssertNil(form.preview)
        form.splitPage = "7"
        XCTAssertEqual(form.preview?.chapters[2].pages, 6..<7)
    }

    func testMergeLabelsAndResultFollowEarlierChapterAndDisableUnavailableActions() throws {
        let draft = makeDraft()
        var first = try XCTUnwrap(ChapterForm(draft: draft, index: 0, readingPageIndex: 0))
        first.mode = .merge
        XCTAssertFalse(first.mergePrevious)
        XCTAssertEqual(first.preview?.chapters.map(\.title), ["一", "三"])
        var middle = try XCTUnwrap(ChapterForm(draft: draft, index: 1, readingPageIndex: 2))
        middle.mode = .merge
        XCTAssertEqual(middle.preview?.chapters.first?.pages, 0..<7)
        middle.mergePrevious = false
        XCTAssertEqual(middle.preview?.chapters.last?.pages, 2..<8)
        var last = try XCTUnwrap(ChapterForm(draft: draft, index: 2, readingPageIndex: 7))
        XCTAssertFalse(last.modes.contains(.split))
        last.mode = .merge
        XCTAssertEqual(last.preview?.chapters.last?.title, "二")
        XCTAssertNil(ChapterForm(draft: draft, index: -1, readingPageIndex: 0))
        XCTAssertNil(ChapterForm(draft: draft, index: 3, readingPageIndex: 0))
    }

    func testLongOutlineReportsOnlyAffectedChaptersEvenWithIdenticalTitles() throws {
        let chapters = (0..<2_000).map { Chapter(title: "小节", pages: ($0 * 4)..<($0 * 4 + 4)) }
        let book = Book(id: "long", url: .temporaryDirectory, title: "长目录", chapters: chapters, pageCount: 8_000)
        let draft = ChapterDraft(book: book)
        var form = try XCTUnwrap(ChapterForm(draft: draft, index: 1500, readingPageIndex: 6002))
        form.startPage = "6000"
        let moved = try XCTUnwrap(form.preview)
        XCTAssertEqual(moved.changes(from: chapters).map(\.pages), [5996..<5999, 5999..<6004])
        form.mode = .split
        form.splitTitle = "小节"
        let split = try XCTUnwrap(form.preview)
        XCTAssertEqual(split.changes(from: chapters).map(\.pages), [6000..<6002, 6002..<6004])
        form.mode = .merge
        let merged = try XCTUnwrap(form.preview)
        XCTAssertEqual(merged.changes(from: chapters).map(\.pages), [5996..<6004])
        XCTAssertEqual(merged.chapters.count, 1_999)
    }
}
