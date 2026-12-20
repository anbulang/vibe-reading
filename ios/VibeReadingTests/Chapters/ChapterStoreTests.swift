import CoreGraphics
import PDFKit
import XCTest
@testable import VibeReading

@MainActor
final class ChapterStoreTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var root: URL { folder.appending(path: "Books") }

    private func sample(pages: Int = 5, outline: Bool = true) throws -> URL {
        let url = folder.appending(path: "sample-\(pages).pdf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        var bounds = CGRect(x: 0, y: 0, width: 360, height: 480)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        for index in 0..<pages {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 20, y: 20, width: 20 * (index + 1), height: 16))
            context.endPDFPage()
        }
        context.closePDF()
        guard outline else { return url }
        let source = try XCTUnwrap(PDFDocument(url: url))
        let pdf = PDFDocument()
        for page in 0..<pages { pdf.insert(try XCTUnwrap(source.page(at: page)), at: page) }
        let bookmarks = PDFOutline()
        pdf.outlineRoot = bookmarks
        for page in stride(from: 0, to: pages, by: 2) {
            let item = PDFOutline()
            item.label = "第\(page / 2 + 1)章"
            item.destination = PDFDestination(page: try XCTUnwrap(pdf.page(at: page)), at: .zero)
            bookmarks.insertChild(item, at: bookmarks.numberOfChildren)
        }
        try XCTUnwrap(pdf.dataRepresentation()).write(to: url, options: .atomic)
        return url
    }

    private func reopen() async throws -> Book {
        let current = try await BookLibrary(root: root).current()
        return try XCTUnwrap(current)
    }

    func testReopenAndResetKeepSource() async throws {
        let url = try sample()
        let original = try Data(contentsOf: url)
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: url)
        let directory = book.url.deletingLastPathComponent()
        let file = directory.appending(path: "chapters.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(book.chapters.map(\.pages), [0..<2, 2..<4, 4..<5])
        let reader = directory.appending(path: "reader.json")
        let ink = directory.appending(path: "ink/0.plist")
        try FileManager.default.createDirectory(at: ink.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sentinel = Data("保留原来的卡片和手写".utf8)
        try sentinel.write(to: reader)
        try sentinel.write(to: ink)
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "新章", firstPage: 2), at: 0)
        try draft.apply(.mergeNext, at: 2)
        let preview = try await reopen()
        XCTAssertEqual(preview.chapters, book.chapters)
        let saved = try await library.saveChapters(draft, for: book)
        XCTAssertEqual(saved.chapters.map(\.pages), [0..<1, 1..<2, 2..<5])
        XCTAssertEqual(saved.chapters.map(\.title), ["第1章", "新章", "第2章"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let reopened = try await reopen()
        XCTAssertEqual(reopened.chapters, saved.chapters)
        XCTAssertEqual(reopened.automaticChapters, book.chapters)
        let alias = folder.appending(path: "renamed.pdf")
        try original.write(to: alias)
        let same = try await library.importPDF(from: alias)
        XCTAssertEqual(same.id, book.id)
        XCTAssertEqual(same.chapters, saved.chapters)
        var reset = ChapterDraft(book: same)
        reset.reset()
        XCTAssertTrue(reset.hasChanges)
        _ = try await library.saveChapters(reset, for: same)
        let restored = try await reopen()
        XCTAssertEqual(restored.chapters, book.chapters)
        XCTAssertFalse(restored.chapterLoadFailed)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(try Data(contentsOf: book.url), original)
        XCTAssertEqual(try Data(contentsOf: reader), sentinel)
        XCTAssertEqual(try Data(contentsOf: ink), sentinel)
    }

    func testNoBookmarksSupportsManualChaptersAfterRelaunch() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample(outline: false))
        XCTAssertEqual(book.chapters.map(\.title), ["未识别章节"])
        var draft = ChapterDraft(book: book)
        try draft.apply(.update(title: "开篇", firstPage: 1), at: 0)
        try draft.apply(.split(title: "尾章", firstPage: 5), at: 0)
        _ = try await library.saveChapters(draft, for: book)
        let restored = try await reopen()
        XCTAssertEqual(restored.chapters.map(\.pages), [0..<4, 4..<5])
        XCTAssertEqual(restored.chapters.map(\.title), ["开篇", "尾章"])
        XCTAssertEqual(restored.automaticChapters, book.chapters)
        XCTAssertFalse(restored.chapters.contains(where: \.needsReview))
    }

    func testChapterMembershipUsesTheNewBoundaryImmediatelyAndAfterReopening() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample(pages: 80, outline: false))
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "第二章", firstPage: 25), at: 0)
        try draft.apply(.split(title: "第三章", firstPage: 64), at: 1)
        let first = try await library.saveChapters(draft, for: book)
        XCTAssertEqual(first.chapter(containing: 48)?.pages, 24..<63)
        var adjustment = ChapterDraft(book: first)
        try adjustment.apply(.split(title: "实例", firstPage: 49), at: 1)
        let saved = try await library.saveChapters(adjustment, for: first)
        let restored = try await reopen()
        for current in [saved, restored] {
            XCTAssertEqual(current.chapter(containing: 47)?.pages, 24..<48)
            XCTAssertEqual(current.chapter(containing: 48)?.pages, 48..<63)
            XCTAssertEqual(current.chapter(containing: 62)?.title, "实例")
            XCTAssertEqual(current.chapter(containing: 63)?.title, "第三章")
            XCTAssertNil(current.chapter(containing: -1))
            XCTAssertNil(current.chapter(containing: 80))
            XCTAssertEqual(ChapterDraft(book: current).cardCounts(on: [24, 47, 48, 48, 62, 63]),
                           [0, 2, 3, 1])
        }
    }

    func testRejectsStaleAndCrossBookDraftsEvenAfterReset() async throws {
        let library = BookLibrary(root: root)
        let first = try sample()
        let a = try await library.importPDF(from: first)
        var draft = ChapterDraft(book: a)
        try draft.apply(.mergeNext, at: 0)
        let updated = try await library.saveChapters(draft, for: a)
        do {
            _ = try await library.saveChapters(draft, for: a)
            XCTFail("不能用旧版本再次保存")
        } catch { }
        var reset = ChapterDraft(book: updated)
        reset.reset()
        let reverted = try await library.saveChapters(reset, for: updated)
        do {
            _ = try await library.saveChapters(draft, for: reverted)
            XCTFail("目录重新变回相同内容也不能接受旧草稿")
        } catch { }
        var editA = ChapterDraft(book: reverted)
        try editA.apply(.mergeNext, at: 0)
        let b = try await library.importPDF(from: sample(pages: 6))
        for target in [b, reverted] {
            do {
                _ = try await library.saveChapters(editA, for: target)
                XCTFail("换书后不能提交旧书的草稿")
            } catch { }
        }
        let current = try await reopen()
        XCTAssertEqual(current.id, b.id)
        XCTAssertEqual(current.chapters, b.automaticChapters)
        let back = try await library.importPDF(from: first)
        XCTAssertEqual(back.chapters, a.automaticChapters)
    }

    func testFailedWritePreservesSavedChaptersAndDraftForRetry() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample())
        var draft = ChapterDraft(book: book)
        try draft.apply(.mergeNext, at: 0)
        let saved = try await library.saveChapters(draft, for: book)
        let file = book.url.deletingLastPathComponent().appending(path: "chapters.json")
        let previousBytes = try Data(contentsOf: file)
        var change = ChapterDraft(book: saved)
        try change.apply(.update(title: "重试保留", firstPage: 1), at: 0)
        let failing = BookLibrary(root: root, writeChapters: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do {
            _ = try await failing.saveChapters(change, for: saved)
            XCTFail("写入失败不能报告保存成功")
        } catch { }
        XCTAssertEqual(try Data(contentsOf: file), previousBytes)
        let before = try await reopen()
        XCTAssertEqual(before.chapters, saved.chapters)
        let after = try await library.saveChapters(change, for: saved)
        XCTAssertEqual(after.chapters.first?.title, "重试保留")
    }

    func testRejectsDamagedOrForeignOverridesWithoutOverwritingThem() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample())
        let file = book.url.deletingLastPathComponent().appending(path: "chapters.json")
        var draft = ChapterDraft(book: book)
        try draft.apply(.mergePrevious, at: 1)
        let saved = try await library.saveChapters(draft, for: book)
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        let valid = try XCTUnwrap(object as? [String: Any])
        let invalid: [[String: Any]] = [
            ["version": 999], ["bookID": "wrong"], ["pageCount": 1], ["entries": []],
            ["entries": [["title": "缺首页", "start": 1]]],
            ["entries": [["title": " ", "start": 0]]],
            ["entries": [["title": "A", "start": 0], ["title": "B", "start": 0]]],
            ["entries": [["title": "A", "start": 0], ["title": "B", "start": 5]]],
            ["entries": [["title": "A", "start": 0], ["title": "B", "start": 4], ["title": "C", "start": 2]]]
        ]
        let malformed = try invalid.map { try JSONSerialization.data(withJSONObject: valid.merging($0) { _, new in new }) }
        for bytes in malformed + [Data("bad json".utf8)] {
            try bytes.write(to: file, options: .atomic)
            let fallback = try await reopen()
            XCTAssertTrue(fallback.chapterLoadFailed)
            XCTAssertEqual(fallback.chapters, book.automaticChapters)
            for target in [saved, fallback] {
                var edit = ChapterDraft(book: target)
                try edit.apply(.update(title: "改名", firstPage: 1), at: 0)
                do {
                    _ = try await library.saveChapters(edit, for: target)
                    XCTFail("不可覆盖损坏的分章存档")
                } catch { }
            }
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
}
