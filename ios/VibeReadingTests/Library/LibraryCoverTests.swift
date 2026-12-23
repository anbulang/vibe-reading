import PDFKit
import XCTest
#if canImport(UIKit)
import SwiftUI
#endif
@testable import VibeReading

private actor CoverAttempts {
    private(set) var count = 0
    func increment() { count += 1 }
}

final class LibraryCoverTests: LibraryTestCase {
    #if canImport(UIKit)
    func testGridAndListShowBothEndsOfALandscapeCoverAtOriginalAspect() async throws {
        let file = try pdf("横版图册", width: 600, height: 300) { context, box in
            context.setFillColor(red)
            context.fill(box)
            context.setFillColor(blue)
            context.fill(CGRect(x: 300, y: 0, width: 300, height: 300))
        }
        let book = ShelfBook(id: "1", title: "横版图册", pageCount: 2)
        let cover = await LibraryCoverRenderer().render(file)
        let image = try XCTUnwrap(cover.image)
        for compact in [false, true] {
            let width: CGFloat = compact ? 60 : 180
            let height: CGFloat = compact ? 80 : 240
            let view = LibraryBookCover(book: book, image: image, compact: compact)
                .frame(width: width, height: height)
                .background(Color.white)
            let rendered = try XCTUnwrap(ImageRenderer(content: view).cgImage)
            XCTAssertEqual(try rgb(rendered, x: 0.1), [255, 0, 0])
            XCTAssertEqual(try rgb(rendered, x: 0.9), [0, 0, 255])
            XCTAssertEqual(try rgb(rendered, x: 0.1, y: 0.1), [255, 255, 255])
            XCTAssertEqual(try rgb(rendered, x: 0.9, y: 0.9), [255, 255, 255])
        }
    }
    #endif

    func testCancelledAndTransientReadsAreRetriedBeforeCachingAGoodCover() async throws {
        let attempts = CoverAttempts()
        let library = BookLibrary(root: root, renderCover: { file, id, version in
            await attempts.increment()
            switch await attempts.count {
            case 1: return .retry
            case 2:
                withUnsafeCurrentTask { $0?.cancel() }
                return .blank
            default: return await LibraryCoverRenderer().render(file, verifying: id, version: version)
            }
        })
        _ = try await library.importPDF(from: sample("重试", pages: 3))
        let items = try await library.shelf()
        let item = try XCTUnwrap(items.first)
        let temporary = await library.cover(for: item)
        XCTAssertNil(temporary.image)
        XCTAssertEqual(temporary.progress(saved: .page(2)), .page(2))
        let task = Task { await library.cover(for: item) }
        let cancelled = await task.value
        XCTAssertNil(cancelled.image)
        let fresh = await library.cover(for: item)
        let again = await library.cover(for: item)
        XCTAssertNotNil(fresh.image)
        XCTAssertTrue(fresh.image === again.image)
        let count = await attempts.count
        XCTAssertEqual(count, 3)
    }

    func testForeignCopyHidesStalePageUntilRestoredAndBlankCopyKeepsProgress() async throws {
        let library = BookLibrary(root: root)
        let original = try pdf("白色首页") { _, _ in }
        let book = try await library.importPDF(from: original)
        try writeRecord(for: book, pageIndex: 1)
        _ = try await library.importPDF(from: sample("正在读", pages: 3))
        let books = try await library.shelf()
        let item = try XCTUnwrap(books.last)
        XCTAssertEqual(item.id, book.id)
        let blank = await library.cover(for: item)
        XCTAssertNil(blank.image)
        let saved = await library.progress(for: item)
        XCTAssertEqual(blank.progress(saved: saved), .page(2))
        let other = try sample("其他书", pages: 4)
        try Data(contentsOf: other).write(to: book.url, options: .atomic)
        let invalid = await library.cover(for: item)
        XCTAssertNil(invalid.image)
        XCTAssertEqual(invalid.progress(saved: nil), .unavailable)
        let stale = try XCTUnwrap(invalid.progress(saved: saved))
        XCTAssertEqual(stale, .unavailable)
        XCTAssertEqual(item.pageLabel(for: stale), "副本不可用")
        XCTAssertEqual(invalid.progress(saved: saved, currentPage: 1), .page(1))
        _ = try await library.importPDF(from: original)
        let repaired = await library.cover(for: item)
        XCTAssertEqual(repaired.progress(saved: saved), .page(2))
    }

    func testLegacyBlankAndForeignCopiesAreCheckedOncePerVersion() async throws {
        let attempts = CoverAttempts()
        let library = BookLibrary(root: root, renderCover: { file, id, version in
            await attempts.increment()
            return await LibraryCoverRenderer().render(file, verifying: id, version: version)
        })
        let source = try pdf("白页") { _, _ in }
        let book = try await library.importPDF(from: source)
        let legacy = try JSONSerialization.data(withJSONObject: ["id": book.id, "title": book.title])
        try legacy.write(to: marker)
        let items = try await library.shelf()
        let item = try XCTUnwrap(items.first)
        XCTAssertNil(item.sourceVersion)
        let other = try sample("另一本", pages: 2)
        for (index, input) in [source, other, source].enumerated() {
            if index > 0 { try Data(contentsOf: input).write(to: book.url, options: .atomic) }
            for _ in 0..<3 {
                let result = await library.cover(for: item).image
                XCTAssertNil(result)
            }
            let count = await attempts.count
            XCTAssertEqual(count, index + 1)
        }
        XCTAssertEqual(try Data(contentsOf: marker), legacy)
    }

    func testPathSwappedToALinkWhileWaitingCannotSupplyForeignCover() async throws {
        let original = try pdf("原件") { _, _ in }
        let other = try pdf("借来的封面") { context, rect in
            context.setFillColor(blue)
            context.fill(rect)
        }
        let library = BookLibrary(root: root, renderCover: { file, id, version in
            let parked = file.deletingLastPathComponent().appending(path: "saved.pdf")
            let fm = FileManager.default
            do {
                try fm.moveItem(at: file, to: parked)
                try fm.createSymbolicLink(at: file, withDestinationURL: other)
                let result = await LibraryCoverRenderer().render(file, verifying: id, version: version)
                try fm.removeItem(at: file)
                try fm.moveItem(at: parked, to: file)
                return result
            } catch {
                XCTFail("未能复现副本变化 \(error)")
                return .retry
            }
        })
        _ = try await library.importPDF(from: original)
        let shelf = try await library.shelf()
        let result = await library.cover(for: shelf[0]).image
        XCTAssertNil(result)
    }

    func testMalformedCoverVersionCannotHideNamesGroupsOrCurrentBook() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("早期文件名", pages: 4))
        let before = try await library.shelf()
        let renamed = try await library.rename(before[0], to: "我的书")
        let group = LibraryGroup(name: "阅读")
        let updated = try await library.updateGroups(.membership(book.id, [group.id], adding: [group]),
                                                      from: LibraryCatalog(books: renamed))
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        var recent = try XCTUnwrap(index["recent"] as? [[String: Any]])
        recent[0]["sourceVersion"] = ["modified": "unknown"]
        index["recent"] = recent
        let corrupt = try JSONSerialization.data(withJSONObject: index)
        try corrupt.write(to: marker)
        let restarted = BookLibrary(root: root)
        let shelf = try await restarted.catalog()
        XCTAssertEqual(shelf.books.map(\.title), ["我的书"])
        XCTAssertEqual(shelf.groups, updated.groups)
        let current = try await restarted.current()
        XCTAssertEqual(current?.id, book.id)
        let rendered = await restarted.cover(for: shelf.books[0]).image
        XCTAssertNotNil(rendered)
        XCTAssertEqual(try Data(contentsOf: marker), corrupt)
    }

    func testCoverIsReadOnlyAndSurvivesRename() async throws {
        let library = BookLibrary(root: root)
        let original = try sample("资料", pages: 4)
        let book = try await library.importPDF(from: original)
        let bytes = try Data(contentsOf: original)
        let notes = try writeRecord(for: book, pageIndex: 2)
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "第二部分", firstPage: 3), at: 0)
        _ = try await library.saveChapters(draft, for: book)
        let directory = book.url.deletingLastPathComponent()
        let chapterFile = directory.appending(path: "chapters.json")
        let chapters = try Data(contentsOf: chapterFile)
        let files = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
        let before = try Data(contentsOf: marker)
        let initial = try await library.catalog()
        let image = await library.cover(for: initial.books[0]).image
        let first = try XCTUnwrap(image)
        XCTAssertEqual(try Data(contentsOf: marker), before)
        let renamed = try await library.rename(initial.books[0], to: "新版")
        let group = LibraryGroup(name: "学习")
        let grouped = try await library.updateGroups(.membership(book.id, [group.id], adding: [group]),
                                                      from: LibraryCatalog(books: renamed))
        let renamedIndex = try Data(contentsOf: marker)
        let cached = await library.cover(for: grouped.books[0]).image
        XCTAssertTrue(first === cached)
        XCTAssertEqual(try Data(contentsOf: marker), renamedIndex)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try Data(contentsOf: book.url), bytes)
        XCTAssertEqual(try Data(contentsOf: recordURL(book)), notes)
        XCTAssertEqual(try Data(contentsOf: chapterFile), chapters)
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted(), files)
    }

    func testSameTitleBooksDisplayTheirOwnFirstPagesAfterReorder() async throws {
        let library = BookLibrary(root: root)
        let first = try await library.importPDF(from: pdf("同名") { context, box in
            context.setFillColor(red)
            context.fill(box)
        })
        let second = try await library.importPDF(from: pdf("同名") { context, box in
            context.setFillColor(blue)
            context.fill(box)
        })
        let initial = try await library.catalog()
        let blueCover = await library.cover(for: initial.books[0]).image
        let redCover = await library.cover(for: initial.books[1]).image
        XCTAssertEqual(try rgb(XCTUnwrap(redCover)), [255, 0, 0])
        XCTAssertEqual(try rgb(XCTUnwrap(blueCover)), [0, 0, 255])
        _ = try await library.open(id: first.id)
        let next = try await library.catalog()
        XCTAssertEqual(next.books.map(\.id), [first.id, second.id])
        let shown = await library.cover(for: next.books[0]).image
        XCTAssertTrue(shown === redCover)
        XCTAssertEqual(initial.codes, next.codes)
    }

    func testCachedCoverNeverFollowsALinkOrSurvivesMissingCopy() async throws {
        let library = BookLibrary(root: root)
        let original = try sample("样书", pages: 2)
        let book = try await library.importPDF(from: original)
        let shelf = try await library.shelf()
        let initial = await library.cover(for: shelf[0]).image
        XCTAssertNotNil(initial)
        try FileManager.default.removeItem(at: book.url)
        let missing = await library.cover(for: shelf[0]).image
        XCTAssertNil(missing)
        try FileManager.default.createSymbolicLink(at: book.url, withDestinationURL: original)
        let linked = await library.cover(for: shelf[0]).image
        XCTAssertNil(linked)
        let invalid = await library.cover(for: ShelfBook(id: "../样书", title: "异常", pageCount: 2)).image
        XCTAssertNil(invalid)
        try FileManager.default.removeItem(at: book.url)
        _ = try await library.importPDF(from: original)
        let restored = await library.cover(for: shelf[0]).image
        XCTAssertNotNil(restored)
        XCTAssertFalse(initial === restored)
        let link = folder.appending(path: "书库链接")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        let redirected = await BookLibrary(root: link).cover(for: shelf[0]).image
        XCTAssertNil(redirected)
    }

    func testReplacedPDFCannotSupplyAnotherBooksCoverEvenAfterRestart() async throws {
        let library = BookLibrary(root: root)
        let original = try sample("原书", pages: 4)
        let book = try await library.importPDF(from: original)
        let shelf = try await library.shelf()
        let first = await library.cover(for: shelf[0]).image
        XCTAssertNotNil(first)
        let foreign = try sample("异书", pages: 9)
        try Data(contentsOf: foreign).write(to: book.url, options: .atomic)
        for reader in [library, BookLibrary(root: root)] {
            let wrong = await reader.cover(for: shelf[0]).image
            XCTAssertNil(wrong)
        }
        _ = try await library.importPDF(from: original)
        let repaired = try await library.shelf()
        let restored = await library.cover(for: repaired[0]).image
        XCTAssertNotNil(restored)
        XCTAssertFalse(first === restored)
    }

    func testCancelledCacheHitAndDeleteThenReimportCannotReuseAnOldCover() async throws {
        let library = BookLibrary(root: root)
        let original = try sample("重导", pages: 3)
        _ = try await library.importPDF(from: original)
        let before = try await library.shelf()
        let image = await library.cover(for: before[0]).image
        XCTAssertNotNil(image)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await library.cover(for: before[0]).image
        }
        let empty = await cancelled.value
        XCTAssertNil(empty)
        _ = try await library.delete(before[0], purge: { _ in throw CocoaError(.fileWriteNoPermission) })
        let deleted = await library.cover(for: before[0]).image
        XCTAssertNil(deleted)
        _ = try await library.importPDF(from: original)
        let after = try await library.shelf()
        let newCover = await library.cover(for: after[0]).image
        XCTAssertNotNil(newCover)
        XCTAssertFalse(image === newCover)
    }

    func testCoverFinishedAfterItsSourceDisappearsIsDiscarded() async throws {
        let library = BookLibrary(root: root, renderCover: { file, id, version in
            let result = await LibraryCoverRenderer().render(file, verifying: id, version: version)
            try? FileManager.default.removeItem(at: file)
            return result
        })
        let book = try await library.importPDF(from: sample("变化", pages: 3))
        let books = try await library.shelf()
        let old = await library.cover(for: books[0]).image
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.url.path))
        XCTAssertNil(old)
    }

    func testLegacyCoverChecksOriginalIdentityWithoutRewritingTheIndex() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("旧书", pages: 3))
        let legacy = try JSONSerialization.data(withJSONObject: ["id": book.id, "title": book.title])
        try legacy.write(to: marker)
        let shelf = try await library.shelf()
        let image = await library.cover(for: shelf[0]).image
        XCTAssertNotNil(image)
        XCTAssertEqual(try Data(contentsOf: marker), legacy)
        try Data(contentsOf: sample("其他书", pages: 6)).write(to: book.url, options: .atomic)
        let wrong = await BookLibrary(root: root).cover(for: shelf[0]).image
        XCTAssertNil(wrong)
        XCTAssertEqual(try Data(contentsOf: marker), legacy)
    }

    private let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private func pdf(_ name: String, width: CGFloat = 360, height: CGFloat = 480,
                     firstPage: (CGContext, CGRect) -> Void) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: name + ".pdf")
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        let pdf = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &box, nil))
        pdf.beginPDFPage(nil)
        firstPage(pdf, box)
        pdf.endPDFPage()
        pdf.beginPDFPage(nil)
        pdf.setFillColor(blue)
        pdf.fill(box)
        pdf.endPDFPage()
        pdf.closePDF()
        return file
    }

    /// 用独立的 sRGB 位图取样，坐标从页面左下角算起。
    private func rgb(_ image: CGImage, x: CGFloat = 0.5, y: CGFloat = 0.5) throws -> [UInt8] {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let sample = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                             bytesPerRow: 4, space: space, bitmapInfo: info))
        let width = CGFloat(image.width), height = CGFloat(image.height)
        sample.draw(image, in: CGRect(x: -width * x, y: -height * y, width: width, height: height))
        let data = try XCTUnwrap(sample.data).assumingMemoryBound(to: UInt8.self)
        return [data[0], data[1], data[2]]
    }

    func testCoverUsesFirstPageAndPreservesAspectRatio() async throws {
        let file = try pdf("第一册") { context, box in
            context.setFillColor(red)
            context.fill(box)
        }
        let result = await LibraryCoverRenderer().render(file).image
        let image = try XCTUnwrap(result)
        XCTAssertEqual(image.width, 384)
        XCTAssertEqual(image.height, 512)
        XCTAssertEqual(try rgb(image), [255, 0, 0])
    }

    func testLargeLandscapeCoverShowsBothEdgesWithoutStretching() async throws {
        let file = try pdf("横向", width: 12000, height: 6000) { context, box in
            context.setFillColor(red)
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: box.height))
            context.setFillColor(blue)
            context.fill(CGRect(x: 10800, y: 0, width: 1200, height: box.height))
        }
        let result = await LibraryCoverRenderer().render(file).image
        let image = try XCTUnwrap(result)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 256)
        XCTAssertEqual(try rgb(image, x: 0.05), [255, 0, 0])
        XCTAssertEqual(try rgb(image), [255, 255, 255])
        XCTAssertEqual(try rgb(image, x: 0.95), [0, 0, 255])
    }

    func testRotationAndOffsetCropKeepPrintedTopOnTheRight() async throws {
        let file = try pdf("旋转") { context, box in
            context.setFillColor(blue)
            context.fill(box)
            context.setFillColor(red)
            context.fill(CGRect(x: 40, y: 220, width: 160, height: 160))
        }
        let document = try XCTUnwrap(PDFDocument(url: file))
        let first = try XCTUnwrap(document.page(at: 0))
        first.setBounds(CGRect(x: 40, y: 60, width: 160, height: 320), for: .cropBox)
        first.rotation = 90
        let saved = folder.appending(path: "旋转裁切.pdf")
        XCTAssertTrue(document.write(to: saved))
        let result = await LibraryCoverRenderer().render(saved).image
        let image = try XCTUnwrap(result)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 256)
        XCTAssertEqual(try rgb(image, x: 0.1), [0, 0, 255])
        XCTAssertEqual(try rgb(image, x: 0.9), [255, 0, 0])
    }

    func testBlankFirstPageDoesNotShowContentFromTheNextPage() async throws {
        let blank = try pdf("空白") { _, _ in }
        let result = await LibraryCoverRenderer().render(blank).image
        XCTAssertNil(result)
    }

    func testInvisibleMarksOutsideCropDoNotAppearOnBlankCover() async throws {
        let file = try pdf("页边") { context, _ in
            context.setFillColor(red)
            context.fill(CGRect(x: 0, y: 0, width: 90, height: 480))
        }
        let document = try XCTUnwrap(PDFDocument(url: file))
        let first = try XCTUnwrap(document.page(at: 0))
        first.setBounds(CGRect(x: 100, y: 10, width: 140, height: 155), for: .cropBox)
        let cropped = folder.appending(path: "裁边.pdf")
        XCTAssertTrue(document.write(to: cropped))
        let image = await LibraryCoverRenderer().render(cropped).image
        XCTAssertNil(image)
    }

    func testProtectedPDFDoesNotProduceACover() async throws {
        let file = try sample("保护", pages: 2)
        let document = try XCTUnwrap(PDFDocument(url: file))
        let protected = folder.appending(path: "加密.pdf")
        XCTAssertTrue(document.write(to: protected, withOptions: [
            .ownerPasswordOption: "owner", .userPasswordOption: "reader"
        ]))
        let encrypted = try XCTUnwrap(CGPDFDocument(protected as CFURL))
        XCTAssertTrue(encrypted.isEncrypted)
        let image = await LibraryCoverRenderer().render(protected).image
        XCTAssertNil(image)
    }

    func testDamagedOrMissingFileDoesNotPreventRenderingTheNextBook() async throws {
        let file = try sample("普通", pages: 1)
        let missing = folder.appending(path: "已移除.pdf")
        let renderer = LibraryCoverRenderer()
        let absent = await renderer.render(missing).image
        XCTAssertNil(absent)
        try Data("damaged PDF".utf8).write(to: missing)
        let damaged = await renderer.render(missing).image
        XCTAssertNil(damaged)
        let next = await renderer.render(file).image
        XCTAssertNotNil(next)
    }

    func testCancelledRenderDoesNotReturnAPage() async throws {
        let file = try sample("取消", pages: 2)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await LibraryCoverRenderer().render(file).image
        }
        let result = await task.value
        XCTAssertNil(result)
    }
}
