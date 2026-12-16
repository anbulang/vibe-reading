import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ReaderControllerTests: XCTestCase {
    func testNewBookBeginsAtTopEvenAfterFittingWidth() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let visible = reader.pdf.convert(page.bounds(for: .cropBox), from: page)
        XCTAssertGreaterThanOrEqual(visible.minY, -1)
        XCTAssertLessThan(visible.minY, 20)
    }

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
        XCTAssertNotNil(reader.pdf.pageOverlayViewProvider)
        XCTAssertEqual(reader.view.interactions.filter { $0 is UIPencilInteraction }.count, 1)
        session.tools.choose(.pencil)
        reader.refreshTools()
        XCTAssertTrue(reader.pdf.isInMarkupMode)
        let page = try XCTUnwrap(pdf.page(at: 0))
        let overlay = reader.pdf.pageOverlayViewProvider?.pdfView(reader.pdf, overlayViewFor: page)
        let canvas = try XCTUnwrap(overlay?.subviews.compactMap { $0 as? PKCanvasView }.first)
        XCTAssertEqual(canvas.drawingPolicy,.pencilOnly)
        XCTAssertFalse(canvas.isScrollEnabled)
        session.tools.choose(.select)
        reader.refreshTools()
        XCTAssertFalse(canvas.isDrawingEnabled)
        XCTAssertFalse(reader.pdf.isInMarkupMode)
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
