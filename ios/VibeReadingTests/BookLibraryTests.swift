import XCTest
import PDFKit
@testable import VibeReading

@MainActor
final class BookLibraryTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func setupBook() throws -> (BookLibrary, URL) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("training.pdf")
        try SamplePDF.make().write(to: url)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        return (BookLibrary(root: folder.appendingPathComponent("Books")),url)
    }

    func testIdentityFollowsBytes() async throws {
        let (library, url) = try setupBook()
        let original = try Data(contentsOf: url)
        let alias = folder.appendingPathComponent("other.pdf")
        try original.write(to: alias)
        let first = try await library.importPDF(from: url)
        XCTAssertEqual(try Data(contentsOf: url), original)
        let copy = try await library.importPDF(from: alias)
        XCTAssertEqual(first.id, copy.id)
        XCTAssertEqual(first.id.count, 64)
        XCTAssertNotEqual(url, first.url)
        try SamplePDF.make(pages: 4).write(to: url)
        let other = try await library.importPDF(from: url)
        XCTAssertNotEqual(other.id, first.id)
        XCTAssertEqual(try Data(contentsOf: first.url), original)
        let last = try await BookLibrary(root: folder.appendingPathComponent("Books")).current()
        XCTAssertEqual(last?.id, other.id)
    }

    func testReadsPDFOutline() async throws {
        let (library, url) = try setupBook()
        XCTAssertEqual(PDFDocument(url: url)?.outlineRoot?.numberOfChildren, 2)
        let book = try await library.importPDF(from: url)
        XCTAssertEqual(book.chapters.map(\.pages), [0..<2, 2..<3])
        XCTAssertEqual(book.pageCount, 3)
    }

    func testRejectedFileKeepsCurrent() async throws {
        let (library,url) = try setupBook()
        let active = try await library.importPDF(from: url)
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        let locked = try XCTUnwrap(pdf.dataRepresentation(options: [PDFDocumentWriteOption.ownerPasswordOption:"owner", PDFDocumentWriteOption.userPasswordOption:"reader"]))
        for data in [Data("corrupt".utf8),locked] {
            try data.write(to: url)
            do { _ = try await library.importPDF(from: url); XCTFail("无效文件不能成为当前书") }
            catch { }
            let book = try await library.current()
            XCTAssertEqual(book?.id, active.id)
        }
        try SamplePDF.make(pages: 6).write(to: url)
        let task = Task { try await library.importPDF(from: url) }
        task.cancel()
        _ = await task.result
        let restored = try await library.current()
        XCTAssertEqual(restored?.id, active.id)
    }
}
