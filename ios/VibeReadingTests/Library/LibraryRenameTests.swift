import XCTest
@testable import VibeReading

final class LibraryRenameTests: LibraryTestCase {
    func testInvisibleEdgesDoNotHideNamesakesOrAllowBlankBookTitles() {
        let a = ShelfBook(id: "aaaaaa", title: "同名", pageCount: 3)
        let b = ShelfBook(id: "bbbbbb", title: "\u{200D} 同名\u{2060}", pageCount: 3)
        let c = ShelfBook(id: "cccccc", title: "👩‍💻", pageCount: 3)
        let d = ShelfBook(id: "dddddd", title: "👩💻", pageCount: 3)
        XCTAssertEqual(ShelfBook.distinguishingCodes(for: [a, b, c, d]), [a.id: "AAAAAA", b.id: "BBBBBB"])
        for name in ["\u{2060}", "\u{200D} \u{FE0F}", b.title] { XCTAssertNil(a.newTitle(name)) }
        XCTAssertEqual(a.newTitle("👩‍💻 ❤️"), "👩‍💻 ❤️")
        XCTAssertEqual(ShelfBook.displayTitle(" \u{2060}", document: nil, id: a.id), "本地 PDF · AAAAAA")
    }

    func testRenamePreservesPositionOrderAndTitleAcrossReimport() async throws {
        let library = BookLibrary(root: root)
        let original = try sample("原文件", pages: 7)
        let a = try await library.importPDF(from: original)
        let bytes = try writeRecord(for: a, pageIndex: 4)
        var draft = ChapterDraft(book: a)
        try draft.apply(.split(title: "后半", firstPage: 4), at: 0)
        let edited = try await library.saveChapters(draft, for: a)
        let b = try await library.importPDF(from: sample("正在读", pages: 3))
        let items = try await library.shelf()
        let updated = try await library.rename(items[1], to: "  我的笔记　")
        XCTAssertEqual(updated.map(\.title), [b.title, "我的笔记"])
        XCTAssertEqual(updated.map(\.id), [b.id, a.id])
        let last = try await library.current()
        XCTAssertEqual(last?.id, b.id)
        let restart = BookLibrary(root: root)
        let reopened = try await restart.open(id: a.id)
        XCTAssertEqual(reopened.title, "我的笔记")
        XCTAssertEqual(reopened.chapterRevision, edited.chapterRevision)
        let copy = folder.appending(path: "另一个文件名.pdf")
        try FileManager.default.copyItem(at: original, to: copy)
        let reimported = try await restart.importPDF(from: copy)
        XCTAssertEqual(reimported.id, a.id)
        XCTAssertEqual(reimported.title, "我的笔记")
        let current = try await BookLibrary(root: root).current()
        XCTAssertEqual(current?.title, "我的笔记")
        let after = try await restart.shelf()
        XCTAssertEqual(after.map(\.id), [a.id, b.id])
        let page = await restart.progress(for: after[0])
        XCTAssertEqual(page, .page(5))
        XCTAssertEqual(try Data(contentsOf: recordURL(a)), bytes)
        XCTAssertEqual(try Data(contentsOf: a.url), try Data(contentsOf: original))
    }

    func testRenameCurrentOnlyUpdatesItsOwnDisplayNameAndMarker() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("同名", pages: 3))
        let b = try await library.importPDF(from: sample("在读", pages: 7))
        let before = try await library.shelf()
        let items = try await library.rename(before[0], to: a.title)
        XCTAssertEqual(items.map(\.id), [b.id, a.id])
        XCTAssertEqual(items.map(\.title), ["同名", "同名"])
        XCTAssertEqual(ShelfBook.distinguishingCodes(for: items).count, 2)
        let index = try JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any]
        XCTAssertEqual(index?["id"] as? String, b.id)
        XCTAssertEqual(index?["title"] as? String, a.title)
        let title = "学习 / 阅读 👩‍💻"
        let result = try await library.rename(items[0], to: title)
        XCTAssertEqual(result.map(\.title), [title, a.title])
        let latest = try await library.current()
        XCTAssertEqual(latest?.title, title)
        XCTAssertEqual(latest?.url, b.url)
    }

    func testFirstRenameKeepsOnlyABookSpecificTitleDigestAcrossRenamesAndReimport() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("原名", pages: 1))
        let b = try await library.importPDF(from: sample("原名", pages: 2))
        let shelf = try await library.shelf()
        let first = try await library.rename(shelf[0], to: "新名")
        let second = try await library.rename(first[1], to: "另一本")
        func storedDigests() throws -> [String: String] {
            let data = try Data(contentsOf: marker)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("原名"))
            let index = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let items = try XCTUnwrap(index["recent"] as? [[String: Any]])
            return try Dictionary(uniqueKeysWithValues: items.map {
                (try XCTUnwrap($0["id"] as? String), try XCTUnwrap($0["originalTitleDigest"] as? String))
            })
        }
        let digests = try storedDigests()
        XCTAssertNotEqual(digests[a.id], digests[b.id])
        _ = try await library.rename(second[0], to: "再改名")
        let alias = folder.appending(path: "重导别名.pdf")
        try FileManager.default.copyItem(at: b.url, to: alias)
        _ = try await BookLibrary(root: root).importPDF(from: alias)
        XCTAssertEqual(try storedDigests(), digests)
    }

    func testInvalidUnchangedAndStaleRenameCannotOverwriteNewerName() async throws {
        let library = BookLibrary(root: root)
        _ = try await library.importPDF(from: sample("原名", pages: 3))
        let items = try await library.shelf()
        let original = try Data(contentsOf: marker)
        for title in ["", " \t　\n", "a\nb", "a\u{0000}b", "   原名   "] {
            do { _ = try await library.rename(items[0], to: title); XCTFail("不应保存无效或相同的标题") }
            catch { }
            XCTAssertEqual(try Data(contentsOf: marker), original)
        }
        _ = try await library.rename(items[0], to: "新名")
        let expected = try Data(contentsOf: marker)
        do { _ = try await library.rename(items[0], to: "过期"); XCTFail("不能覆盖刚修改的书名") }
        catch { }
        XCTAssertEqual(try Data(contentsOf: marker), expected)
    }

    func testLegacyRenameNeverSelectsAnotherBookAndHandlesNoCurrent() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 3, title: "旧版文档"))
        let b = try await library.importPDF(from: sample("乙", pages: 4))
        try JSONSerialization.data(withJSONObject: ["id": b.id, "title": b.title]).write(to: marker)
        let old = try await library.shelf()
        let named = try await library.rename(old[1], to: "改名")
        XCTAssertEqual(named.map(\.id), [b.id, a.id])
        let current = try await library.current()
        XCTAssertEqual(current?.title, b.title)
        try FileManager.default.removeItem(at: marker)
        let recovered = try await library.shelf()
        let noCurrent = try await library.rename(recovered[0], to: "找回的书")
        let reopened = BookLibrary(root: root)
        let after = try await reopened.shelf()
        XCTAssertEqual(noCurrent, after)
        XCTAssertEqual(after.map(\.id), recovered.map(\.id))
        XCTAssertEqual(after.first?.title, "找回的书")
        let none = try await reopened.current()
        XCTAssertNil(none)
    }

    func testRenameWriteFailureLeavesPreviousNameAndOriginalFiles() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 3))
        let bytes = try writeRecord(for: a, pageIndex: 2)
        let original = try Data(contentsOf: marker)
        let items = try await library.shelf()
        let full = BookLibrary(root: root, writeCurrent: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do { _ = try await full.rename(items[0], to: "无法保存"); XCTFail("必须报告写入失败") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try Data(contentsOf: marker), original)
        XCTAssertEqual(try Data(contentsOf: recordURL(a)), bytes)
        let after = try await library.shelf()
        XCTAssertEqual(items, after)
    }
}
