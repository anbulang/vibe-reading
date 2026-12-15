import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ReaderRestorationTests: XCTestCase {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let key = PageKey(bookID:"book",index:48)
    override func tearDown() { try? FileManager.default.removeItem(at:root) }

    func testEndBeforeDrawingChange() async throws {
        let session = ReaderSession(root: root)
        let provider = PageOverlayProvider(session: session, pdf: PDFView())
        let doc = try XCTUnwrap(PDFDocument(data: SamplePDF.make()))
        let pdf = PDFView()
        pdf.document = doc
        provider.bookID = key.bookID
        let page = try XCTUnwrap(doc.page(at: 0))
        let view = try XCTUnwrap(provider.pdfView(pdf, overlayViewFor: page) as? InkCanvas)
        view.canvasViewDidBeginUsingTool(view.canvas)
        view.canvasViewDidEndUsingTool(view.canvas)
        provider.pdfView(pdf, willEndDisplayingOverlayView: view, for: page)
        XCTAssertTrue(provider.pdfView(pdf, overlayViewFor: page) === view)
        let original = PageKey(bookID: key.bookID,index:0)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1),for:original,token:view.token))
        await session.flush()
        let disk = try await ReaderStore(root:root).loadInk(original)
        let other = try await ReaderStore(root:root).loadInk(.init(bookID:key.bookID,index:1))
        XCTAssertEqual(disk?.revision,1)
        XCTAssertNil(other)
    }

    func testRestoredCanvasDoesNotDirtyInk() async throws {
        let session = ReaderSession(root:root)
        let pdf = PDFView()
        let doc = try XCTUnwrap(PDFDocument(data: SamplePDF.make()))
        pdf.document = doc
        let provider = PageOverlayProvider(session:session,pdf:pdf)
        provider.bookID = key.bookID
        let original = PageKey(bookID:key.bookID,index:0)
        _ = try await session.store.saveInk(DrawingSample.make(7), for:original)
        let page = try XCTUnwrap(doc.page(at:0))
        let layer = try XCTUnwrap(provider.pdfView(pdf,overlayViewFor:page) as? InkCanvas)
        for _ in 0..<60 where layer.canvas.drawing.strokes.isEmpty {
            try await Task.sleep(for:.milliseconds(10))
        }
        XCTAssertEqual(layer.canvas.drawing.strokes.count,1)
        layer.capture()
        await session.flush()
        let disk = try await session.store.loadInk(original)
        XCTAssertEqual(disk?.revision,7)
    }

    func testPencilAttributesSurviveLateUpdate() async throws {
        let store = ReaderStore(root:root)
        _ = try await store.saveInk(DrawingSample.make(1,estimated:true),for:key)
        _ = try await store.saveInk(DrawingSample.make(2),for:key)
        let loaded = try await ReaderStore(root:root).loadInk(key)
        let drawing = try PKDrawing(data: XCTUnwrap(loaded).drawingData)
        let stroke = try XCTUnwrap(drawing.strokes.first)
        XCTAssertEqual(stroke.ink.inkType,.pencil)
        XCTAssertEqual(stroke.ink.color.cgColor.components?.prefix(3).last ?? 0,1,accuracy:0.01)
        XCTAssertEqual(stroke.path.count,4)
        for (point, expected) in zip(stroke.path,DrawingSample.samples) {
            XCTAssertEqual(point.force, expected.0, accuracy: 0.001)
            XCTAssertEqual(point.altitude, expected.1, accuracy: 0.001)
            let delta = point.azimuth - expected.2
            XCTAssertLessThan(abs(atan2(sin(delta),cos(delta))),0.001)
        }
    }

    func testRestoreAtDifferentWidth() async throws {
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories:true)
        let file = root.appendingPathComponent("training.pdf")
        try SamplePDF.make().write(to:file)
        let session = ReaderSession(root:root)
        await session.load(file)
        session.savePosition(.init(pageIndex:1, pagePoint:CGPoint(x:260,y:500), fitRatio:2))
        session.tools.choose(.pen)
        session.tools.color = .green
        session.showsSidebar = true
        await session.flush()
        let reopened = ReaderSession(root:root)
        await reopened.restore()
        let position = try XCTUnwrap(reopened.record.position)
        XCTAssertEqual(reopened.page,1)
        XCTAssertEqual(position.pagePoint,CGPoint(x:260,y:500))
        XCTAssertEqual(position.scale(fit:0.75,maximum:1.25),1.25)
        XCTAssertTrue(reopened.showsSidebar)
        XCTAssertEqual(reopened.tools.color,.green)
        XCTAssertEqual(reopened.tools.current,.pen)
        let reader = ReaderController(session:reopened)
        reader.loadViewIfNeeded()
        let book = try XCTUnwrap(reopened.book)
        reader.open(book)
        let original = reader.pdf.document
        reopened.showsSidebar.toggle()
        reader.open(book)
        XCTAssertTrue(reader.pdf.document === original)
    }
}
