import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ReaderControllerTests: XCTestCase {
    func testSavedZoomFollowsTheRotatedAnchorPageNotTheCoverOnRemount() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let first = try await testReader(in: root, pages: 5)
        let book = try XCTUnwrap(first.session.book)
        let session = first.session
        let target = try XCTUnwrap(first.pdf.document?.page(at: 2))
        target.rotation = 90
        first.pdf.layoutDocumentView()
        let box = target.bounds(for: .cropBox)
        first.pdf.scaleFactor = first.pdf.bounds.width / box.height * 2
        first.go(toPage: 2)
        first.view.layoutIfNeeded()
        first.captureState()
        let before = try XCTUnwrap(session.record.position)
        XCTAssertEqual(before.pageIndex, 2)
        XCTAssertEqual(before.fitRatio, 2, accuracy: 0.02)
        first.stop()

        for readOnly in [false, true] {
            session.readOnly = readOnly
            session.savePosition(before)
            let next = ReaderController(session: session)
            session.controller = next
            next.loadViewIfNeeded()
            next.view.frame = CGRect(x: 0, y: 0, width: 800, height: 700)
            next.open(book)
            let anchor = try XCTUnwrap(next.pdf.document?.page(at: 2))
            anchor.rotation = 90
            next.view.layoutIfNeeded()
            XCTAssertEqual(next.pdf.scaleFactor, next.pdf.bounds.width / box.height * 2, accuracy: 0.01)
            let top = CGPoint(x: next.pdf.bounds.midX, y: next.pdf.bounds.minY)
            XCTAssertTrue(next.pdf.page(for: top, nearest: true) === anchor)
            let actual = next.pdf.convert(top, to: anchor)
            XCTAssertEqual(actual.x, before.pagePoint.x, accuracy: 2)
            XCTAssertEqual(actual.y, before.pagePoint.y, accuracy: 2)
            next.stop()
        }
    }

    func testChapterJumpUsesDisplayedUpperLeftOfRotatedCropAtZoom() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let pdf = reader.pdf
        let page = try XCTUnwrap(pdf.document?.page(at: 2))
        page.setBounds(CGRect(x: 12, y: 28, width: 579, height: 740), for: .cropBox)
        pdf.scaleFactor = reader.fitScale * 2.5
        for rotation in [90, 180, 270, 0] {
            page.rotation = rotation
            pdf.layoutDocumentView()
            reader.go(toPage: 0)
            reader.go(toPage: 2)
            pdf.layoutIfNeeded()
            let shown = pdf.convert(page.bounds(for: .cropBox), from: page)
            XCTAssertEqual(shown.minX, 0, accuracy: 2, "旋转 \(rotation)° \(shown)")
            XCTAssertEqual(shown.minY, 0, accuracy: 2, "旋转 \(rotation)° \(shown)")
            XCTAssertEqual(reader.session.page, 2)
        }
    }

    func testCannotChangeChapterWithPenDown() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let pdf = reader.pdf
        let original = try XCTUnwrap(pdf.currentPage)
        for activity in [PenActivity.drawing, .lasso] {
            reader.session.tools.activity = activity
            reader.go(toPage: 2)
            XCTAssertTrue(pdf.currentPage === original)
            XCTAssertEqual(reader.session.page, 0)
        }
        reader.session.tools.activity = .idle
        reader.go(toPage: 2)
        XCTAssertEqual(reader.session.page, 2)
    }

    func testUndoTargetsCurrentPageEvenWhenLastEditedNeighborIsInWindow() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }
        let pdf = reader.pdf
        let provider = PageOverlayProvider(session: reader.session, pdf: pdf)
        provider.bookID = reader.bookID
        let doc = try XCTUnwrap(pdf.document)
        let a = try XCTUnwrap(provider.pdfView(pdf, overlayViewFor: XCTUnwrap(doc.page(at: 0))) as? InkCanvas)
        let b = try XCTUnwrap(provider.pdfView(pdf, overlayViewFor: XCTUnwrap(doc.page(at: 1))) as? InkCanvas)
        window.addSubview(a)
        window.addSubview(b)
        XCTAssertNotNil(b.window)
        b.canvas.tool = PKEraserTool(.vector)
        b.canvasViewDidBeginUsingTool(b.canvas)
        b.canvasViewDidEndUsingTool(b.canvas)
        let currentUndo = try XCTUnwrap(a.canvas.undoManager)
        let neighborUndo = try XCTUnwrap(b.canvas.undoManager)
        for manager in [currentUndo, neighborUndo] {
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            manager.registerUndo(withTarget: self) { _ in }
            manager.endUndoGrouping()
        }
        reader.session.page = 0
        provider.undo(redo: false)
        XCTAssertFalse(currentUndo.canUndo)
        XCTAssertTrue(neighborUndo.canUndo)
    }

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
