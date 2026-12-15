import XCTest
import PDFKit
@testable import VibeReading

@MainActor
final class ReaderControllerTests: XCTestCase {
    func testOpeningOnceJumpingAndCancelling() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("demo.pdf")
        try SamplePDF.make().write(to: file)
        let session = ReaderSession(root: root.appendingPathComponent("Books"))
        await session.load(file)
        let book = try XCTUnwrap(session.book)
        let reader = ReaderController(session: session)
        reader.loadViewIfNeeded()
        reader.view.frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        reader.open(book)
        reader.view.layoutIfNeeded()
        let pdf = try XCTUnwrap(reader.pdf.document)
        XCTAssertEqual(pdf.pageCount, 3)
        XCTAssertFalse(session.showsSidebar)
        reader.go(toPage: 2)
        reader.open(book)
        XCTAssertTrue(reader.pdf.document === pdf)
        XCTAssertEqual(session.chapter?.pages, 2..<3)
        XCTAssertTrue(reader.pdf.currentPage === pdf.page(at: 2))
        await session.load(nil)
        XCTAssertEqual(session.book?.id, book.id)
        XCTAssertEqual(session.page, 2)
        reader.go(toPage: 1)
        XCTAssertEqual(session.chapter?.pages, 0..<2)
    }
}
