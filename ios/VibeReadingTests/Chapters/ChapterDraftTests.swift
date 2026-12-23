import XCTest
@testable import VibeReading

final class ChapterDraftTests: XCTestCase {
    private func book(pages: Int = 5, starts: [Int] = [0, 2, 4]) -> Book {
        let entries = starts.enumerated().map { OutlineEntry(title: "章节\($0.offset + 1)", start: $0.element) }
        return Book(id: "test", url: .temporaryDirectory, title: "五页样书",
                    chapters: ChapterIndex.make(pageCount: pages, entries: entries), pageCount: pages)
    }

    func testInvisibleChapterNamesRequireCorrectionWithoutChangingEmoji() throws {
        var draft = ChapterDraft(book: book())
        for title in ["\u{2060}", "\u{200D} \u{FE0F}"] {
            XCTAssertThrowsError(try draft.apply(.update(title: title, firstPage: 1), at: 0))
            XCTAssertThrowsError(try draft.apply(.split(title: title, firstPage: 2), at: 0))
            let chapters = ChapterIndex.make(pageCount: 2, entries: [.init(title: title, start: 0)])
            XCTAssertEqual(chapters.first?.title, "第 1 页")
            XCTAssertEqual(chapters.first?.needsReview, true)
        }
        XCTAssertFalse(draft.hasChanges)
        try draft.apply(.update(title: " 👩‍💻 ❤️ ", firstPage: 1), at: 0)
        XCTAssertEqual(draft.chapters.first?.title, "👩‍💻 ❤️")
    }

    func testSplitMoveMergeAndUndo() throws {
        let original = book()
        var draft = ChapterDraft(book: original)
        try draft.apply(.split(title: "  第 2 页  ", firstPage: 2), at: 0)
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<1, 1..<2, 2..<4, 4..<5])
        XCTAssertEqual(draft.chapters.map(\.title), ["章节1", "第 2 页", "章节2", "章节3"])
        XCTAssertEqual(original.chapters.map(\.pages), [0..<2, 2..<4, 4..<5])
        try draft.apply(.update(title: "新章名", firstPage: 4), at: 2)
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<1, 1..<3, 3..<4, 4..<5])
        try draft.apply(.mergePrevious, at: 3)
        XCTAssertEqual(draft.chapters.last?.title, "新章名")
        XCTAssertEqual(draft.chapters.last?.pages, 3..<5)
        try draft.apply(.mergeNext, at: 0)
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<3, 3..<5])
        XCTAssertEqual(draft.chapters.first?.title, "章节1")
        XCTAssertTrue(draft.hasChanges)
        draft.undo()
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<1, 1..<3, 3..<5])
        draft.reset()
        XCTAssertFalse(draft.hasChanges)
        draft.undo()
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<1, 1..<3, 3..<5])
        for _ in 0..<5 { draft.undo() }
        XCTAssertFalse(draft.hasChanges)
        XCTAssertFalse(draft.canUndo)
    }

    func testInvalidEditsCannotDropPagesOrCreateUndoSteps() {
        var draft = ChapterDraft(book: book())
        let attempts: [(Int, ChapterEdit)] = [
            (0, .update(title: "前言", firstPage: 2)),
            (1, .update(title: "空章", firstPage: 1)),
            (1, .update(title: "越界", firstPage: 5)),
            (1, .update(title: " \n\t", firstPage: 3)),
            (0, .split(title: "重复", firstPage: 1)),
            (0, .split(title: "", firstPage: 2)),
            (1, .split(title: "越界", firstPage: 5)),
            (2, .split(title: "溢出", firstPage: Int.min)),
            (0, .update(title: "溢出", firstPage: Int.max)),
            (0, .mergePrevious), (2, .mergeNext), (-1, .mergeNext), (3, .mergePrevious)
        ]
        for (index, edit) in attempts {
            XCTAssertThrowsError(try draft.apply(edit, at: index))
            XCTAssertEqual(draft.chapters.map(\.pages), [0..<2, 2..<4, 4..<5])
            XCTAssertFalse(draft.hasChanges)
            XCTAssertFalse(draft.canUndo)
        }
    }

    func testUnchangedEditAndResetDoNotAddHistory() throws {
        var draft = ChapterDraft(book: book())
        try draft.apply(.update(title: " 章节1\n", firstPage: 1), at: 0)
        draft.reset()
        XCTAssertFalse(draft.canUndo)
        XCTAssertFalse(draft.hasChanges)
    }

    func testMissingAndConflictingBookmarksCanBeCorrected() throws {
        var draft = ChapterDraft(book: book(starts: []))
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<5])
        XCTAssertTrue(draft.chapters[0].needsReview)
        try draft.apply(.update(title: "开始", firstPage: 1), at: 0)
        try draft.apply(.split(title: "结束", firstPage: 5), at: 0)
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<4, 4..<5])
        XCTAssertFalse(draft.chapters[0].needsReview)
        XCTAssertEqual(draft.chapters[1].pageLabel, "第 5 页")
        XCTAssertEqual(draft.chapters[0].pageLabel, "第 1–4 页")
        draft.reset()
        XCTAssertTrue(draft.chapters[0].needsReview)
        let partial = book(starts: [2, 2, 4])
        XCTAssertEqual(partial.chapters.map(\.title), ["前置页", "章节1", "章节3"])
        XCTAssertTrue(partial.chapters[1].needsReview)
        XCTAssertFalse(partial.chapters[2].needsReview)
    }

    func testEveryLegalBoundaryPreservesCoverageAndCountsBySourcePage() throws {
        let sample = book(pages: 9, starts: [0, 3, 6])
        for index in sample.chapters.indices {
            for page in 0...10 {
                let moves: [(ChapterEdit, Bool)] = [
                    (.update(title: "改", firstPage: page), [1...1, 2...6, 5...9][index].contains(page)),
                    (.split(title: "拆", firstPage: page), [2...3, 5...6, 8...9][index].contains(page))
                ]
                for (edit, allowed) in moves {
                    var draft = ChapterDraft(book: sample)
                    if allowed {
                        try draft.apply(edit, at: index)
                    } else {
                        XCTAssertThrowsError(try draft.apply(edit, at: index))
                    }
                    XCTAssertEqual(draft.chapters.flatMap { Array($0.pages) }, Array(0..<9))
                    XCTAssertTrue(draft.chapters.allSatisfy { !$0.pages.isEmpty })
                    XCTAssertEqual(draft.cardCounts(on: [2, 2, 3, 8]).reduce(0, +), 4)
                }
            }
        }
        var draft = ChapterDraft(book: sample)
        try draft.apply(.split(title: "新章", firstPage: 3), at: 0)
        XCTAssertEqual(draft.cardCounts(on: [8, 2, 2, 3, -1, 9]), [0, 2, 1, 1])
    }

    func testSinglePageCanBeRenamedButCannotBeSplitOrMerged() throws {
        var draft = ChapterDraft(book: book(pages: 1, starts: []))
        try draft.apply(.update(title: "单页", firstPage: 1), at: 0)
        XCTAssertEqual(draft.chapters.map(\.title), ["单页"])
        XCTAssertNil(draft.splitPages(at: 0))
        XCTAssertThrowsError(try draft.apply(.split(title: "尾", firstPage: 2), at: 0))
        XCTAssertThrowsError(try draft.apply(.mergePrevious, at: 0))
        XCTAssertThrowsError(try draft.apply(.mergeNext, at: 0))
        XCTAssertEqual(draft.chapters.map(\.pages), [0..<1])
    }
}
