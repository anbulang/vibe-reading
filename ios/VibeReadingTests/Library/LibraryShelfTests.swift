import CoreGraphics
import XCTest
@testable import VibeReading

@MainActor
class LibraryTestCase: XCTestCase {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var root: URL { folder.appending(path: "Books") }
    var marker: URL { root.appending(path: "current.json") }

    func sample(_ name: String, pages: Int, title: String? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: name + ".pdf")
        var box = CGRect(x: 0, y: 0, width: 360, height: 480)
        let metadata = title.map { [kCGPDFContextTitle as String: $0] as CFDictionary }
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, metadata))
        for index in 0..<pages {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: index + 5, y: 32, width: index + 12, height: 15))
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    @discardableResult
    func writeRecord(for book: Book, pageIndex: Int) throws -> Data {
        let values: [String: Any] = [
            "version": 1, "revision": 3,
            "position": ["pageIndex": pageIndex, "pagePoint": [34, 180], "fitRatio": 1.25],
            "mode": "select", "color": "blue", "inkTool": "pencil", "showsSidebar": false
        ]
        let bytes = try JSONSerialization.data(withJSONObject: values)
        try bytes.write(to: recordURL(book), options: .atomic)
        return bytes
    }

    func recordURL(_ book: Book) -> URL {
        book.url.deletingLastPathComponent().appending(path: "reader.json")
    }
}

final class LibraryShelfTests: LibraryTestCase {
    func testDuplicateCodesStayDistinctWhenLongTitlesAndFirstSixCharactersMatch() {
        let title = String(repeating: "同名长标题", count: 25)
        let a = ShelfBook(id: "aaaaaa10" + String(repeating: "0", count: 56), title: title, pageCount: 4)
        let b = ShelfBook(id: "aaaaaa20" + String(repeating: "0", count: 56), title: title, pageCount: 4)
        let codes = ShelfBook.distinguishingCodes(for: [a, b])
        XCTAssertNotEqual(codes[a.id], codes[b.id])
        XCTAssertEqual(codes, ShelfBook.distinguishingCodes(for: [b, a]))
        XCTAssertFalse(codes.values.contains { $0.contains(title) })
        XCTAssertTrue(ShelfBook.distinguishingCodes(for: [a]).isEmpty)
    }

    func testOnlyDuplicateTitlesGetStableLabelsEvenWhenPageCountsMatch() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("读本", pages: 3, title: "第一版"))
        let b = try await library.importPDF(from: sample("读本", pages: 3, title: "第二版"))
        let c = try await library.importPDF(from: sample("笔记", pages: 4))
        let books = try await library.shelf()
        let labels = ShelfBook.distinguishingCodes(for: books)
        XCTAssertNil(labels[c.id])
        XCTAssertTrue(try XCTUnwrap(labels[a.id]).hasPrefix(a.id.prefix(6).uppercased()))
        XCTAssertNotEqual(labels[a.id], labels[b.id])
        let reopened = try await library.open(id: a.id)
        XCTAssertEqual(reopened.title, "读本")
        let reordered = try await library.shelf()
        XCTAssertEqual(ShelfBook.distinguishingCodes(for: reordered), labels)
    }

    func testLegacyBookOrderUsesLastRecordThenSourceDateAfterKnownBooks() async throws {
        let library = BookLibrary(root: root)
        let a = try await library.importPDF(from: sample("甲", pages: 3))
        let b = try await library.importPDF(from: sample("乙", pages: 5))
        let c = try await library.importPDF(from: sample("丙", pages: 7))
        let current = try await library.importPDF(from: sample("丁", pages: 9))
        let legacy = try JSONSerialization.data(withJSONObject: ["id": current.id, "title": current.title])
        try legacy.write(to: marker, options: .atomic)
        try writeRecord(for: a, pageIndex: 1)
        try writeRecord(for: b, pageIndex: 4)
        for (n, url) in [recordURL(b), c.url, recordURL(a)].enumerated() {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(n + 1) * 1_000)],
                                                  ofItemAtPath: url.path)
        }
        let books = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(books.map(\.id), [current.id, a.id, c.id, b.id])
        XCTAssertEqual(try Data(contentsOf: marker), legacy)
    }

    func testRowLabelsShowActualPagesAndNeverInventUnavailableProgress() {
        let book = ShelfBook(id: "book", title: "示例", pageCount: 4)
        XCTAssertEqual(book.pageLabel(for: .page(3)), "第 3 页 / 共 4 页")
        XCTAssertEqual(book.pageLabel(for: .page(0)), "进度未知 · 共 4 页")
        XCTAssertEqual(book.pageLabel(for: .page(5)), "进度未知 · 共 4 页")
        XCTAssertEqual(book.pageLabel(for: .unknown), "进度未知 · 共 4 页")
        XCTAssertEqual(book.pageLabel(for: .unavailable), "副本不可用")
        let missing = ShelfBook(id: "missing", title: "找不到的书", pageCount: nil)
        XCTAssertEqual(missing.pageLabel(for: .page(1)), "副本不可用")
    }

    func testRecentsSurviveRestartAndRenamedImport() async throws {
        let library = BookLibrary(root: root)
        let first = try await library.importPDF(from: sample("第一本", pages: 5))
        let bytes = try writeRecord(for: first, pageIndex: 3)
        let second = try await library.importPDF(from: sample("第二本", pages: 2))
        let initial = try await library.shelf()
        XCTAssertEqual(initial.map(\.id), [second.id, first.id])
        let renamed = folder.appending(path: "新书名.pdf")
        try FileManager.default.copyItem(at: first.url, to: renamed)
        let same = try await library.importPDF(from: renamed)
        XCTAssertEqual(same.id, first.id)
        let restarted = BookLibrary(root: root)
        let books = try await restarted.shelf()
        XCTAssertEqual(books.map(\.title), ["新书名", "第二本"])
        XCTAssertEqual(books.map(\.pageCount), [5, 2])
        let progress = await restarted.progress(for: books[0])
        XCTAssertEqual(progress, .page(4))
        XCTAssertEqual(try Data(contentsOf: recordURL(first)), bytes)
        let current = try await restarted.current()
        XCTAssertEqual(current?.title, "新书名")
        let legacyHeader = try JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any]
        XCTAssertEqual(legacyHeader?["id"] as? String, first.id)
        XCTAssertEqual(legacyHeader?["title"] as? String, "新书名")
    }

    func testDistinctPDFsWithTheSameNameRemainSeparate() async throws {
        let library = BookLibrary(root: root)
        let first = try await library.importPDF(from: sample("资料", pages: 2))
        let second = try await library.importPDF(from: sample("资料", pages: 6))
        let books = try await library.shelf()
        XCTAssertEqual(books.map(\.id), [second.id, first.id])
        XCTAssertEqual(books.map(\.title), ["资料", "资料"])
        XCTAssertEqual(books.map(\.pageCount), [6, 2])
    }

    func testLegacyBooksAreRecoveredWithoutWritingToThemOrLosingLastTitle() async throws {
        let library = BookLibrary(root: root)
        let old = try await library.importPDF(from: sample("旧文件", pages: 12, title: "  旧书内页标题  "))
        let last = try await library.importPDF(from: sample("上次阅读", pages: 3))
        let oldBytes = try Data(contentsOf: old.url)
        let record = try writeRecord(for: old, pageIndex: 11)
        let legacy = try JSONSerialization.data(withJSONObject: ["id": last.id, "title": last.title])
        try legacy.write(to: marker, options: .atomic)
        let reopened = BookLibrary(root: root)
        let recovered = try await reopened.shelf()
        XCTAssertEqual(recovered.map(\.id), [last.id, old.id])
        XCTAssertEqual(recovered.map(\.title), ["上次阅读", "旧书内页标题"])
        let progress = await reopened.progress(for: recovered[1])
        XCTAssertEqual(progress, .page(12))
        XCTAssertEqual(try Data(contentsOf: marker), legacy)

        // 首次升级后直接导入新书，即使从未打开过书库也不能丢掉旧书名。
        let another = BookLibrary(root: root)
        let new = try await another.importPDF(from: sample("第三本", pages: 7))
        let after = try await another.shelf()
        XCTAssertEqual(after.map(\.id), [new.id, last.id, old.id])
        XCTAssertEqual(after.map(\.title), ["第三本", "上次阅读", "旧书内页标题"])
        XCTAssertEqual(try Data(contentsOf: old.url), oldBytes)
        XCTAssertEqual(try Data(contentsOf: recordURL(old)), record)
    }

    func testEmptyShelfAndDamagedOrMissingPointerStillAllowDiscovery() async throws {
        let library = BookLibrary(root: root)
        let empty = try await library.shelf()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        let a = try await library.importPDF(from: sample("甲", pages: 5))
        let b = try await library.importPDF(from: sample("乙", pages: 4))
        let damaged = Data("broken pointer".utf8)
        try damaged.write(to: marker)
        let recovered = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(Set(recovered.map(\.id)), [a.id, b.id])
        XCTAssertEqual(Set(recovered.map(\.title)).count, 2)
        XCTAssertTrue(recovered.allSatisfy { !$0.title.isEmpty && $0.title != "source" })
        XCTAssertEqual(try Data(contentsOf: marker), damaged)
        try FileManager.default.removeItem(at: marker)
        let withoutMarker = try await library.shelf()
        XCTAssertEqual(Set(withoutMarker.map(\.id)), [a.id, b.id])
    }

    func testProgressTracksRecordWithoutWritingOrGuessingDamagedPages() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("进度", pages: 8))
        let shelf = try await library.shelf()
        let item = try XCTUnwrap(shelf.first)
        let initial = await library.progress(for: item)
        XCTAssertEqual(initial, .page(1))
        for index in [1, 7, 4, 0] {
            try writeRecord(for: book, pageIndex: index)
            let page = await library.progress(for: item)
            XCTAssertEqual(page, .page(index + 1))
        }
        for invalid in [-1, 8, Int.max] {
            let original = try writeRecord(for: book, pageIndex: invalid)
            let page = await library.progress(for: item)
            XCTAssertEqual(page, .unknown)
            XCTAssertEqual(try Data(contentsOf: recordURL(book)), original)
        }
        for bytes in [Data("{}".utf8), Data("bad".utf8), Data(#"{"version":42,"position":{"pageIndex":3}}"#.utf8)] {
            try bytes.write(to: recordURL(book))
            let page = await library.progress(for: item)
            XCTAssertEqual(page, .unknown)
            XCTAssertEqual(try Data(contentsOf: recordURL(book)), bytes)
        }
        try FileManager.default.removeItem(at: book.url)
        let missing = await library.progress(for: item)
        XCTAssertEqual(missing, .unavailable)
        let stillListed = try await library.shelf()
        XCTAssertEqual(stillListed.map(\.id), [book.id])
    }
}
