import XCTest
import PencilKit
import PDFKit
@testable import VibeReading

@MainActor
final class AttachmentEditorTests: XCTestCase {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    func testLiveLayerLassoUsesOriginalCanvasCoordinates() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let pdf = reader.pdf
        let page = try XCTUnwrap(pdf.document?.page(at: 0))
        let layer = try XCTUnwrap(reader.overlays.pdfView(pdf, overlayViewFor: page) as? InkCanvas)
        if layer.superview == nil {
            layer.frame = pdf.convert(page.bounds(for: .cropBox),from: page)
            pdf.addSubview(layer)
        }
        session.tools.choose(.pencil)
        reader.refreshTools()
        for _ in 0..<100 where !layer.canvas.isDrawingEnabled {
            layer.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(layer.canvas.isDrawingEnabled)
        layer.canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(), DrawingSample.stroke(y: 230)])
        let before = layer.canvas.drawing
        session.beginLasso()
        let overlay = try XCTUnwrap(layer.subviews.compactMap { $0 as? LassoOverlay }.first)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertFalse(layer.canvas.isDrawingEnabled)
        // 模拟原画布投影到缩放后的显示层，套索输入仍按屏幕上显示的坐标给出。
        layer.canvas.transform = layer.canvas.transform.scaledBy(x: 1.7, y: 1.7)
        let id = UUID()
        let points = LassoSample.square.map { layer.canvas.convert($0, to: overlay) }
        overlay.sample(.began(id,points[0],0,nil))
        for point in points.dropFirst() { overlay.sample(.moved(id,point,10,nil)) }
        overlay.sample(.ended(id,points[0]))
        let selected = try XCTUnwrap(session.attachmentPreview)
        XCTAssertEqual(try PKDrawing(data: selected.drawingData).strokes.count,1)
        XCTAssertEqual(layer.canvas.drawing, before)
        session.cancelAttachment()
        XCTAssertTrue(layer.canvas.isDrawingEnabled)
        XCTAssertTrue(overlay.isHidden)
        XCTAssertEqual(layer.canvas.drawing, before)
        await session.flush()
    }

    func testCancelledLoopDoesNotMutate() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        session.tools.choose(.pen)
        session.tools.color = .red
        let original = PKDrawing(strokes: [DrawingSample.stroke()])
        let page = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        session.beginLasso()
        XCTAssertEqual(session.tools.current, .lasso)
        session.finishLoop(drawing: original, polygon: LassoSample.square, page: page, geometry: LassoSample.geometry)
        XCTAssertNotNil(session.attachmentPreview)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        session.cancelAttachment()
        XCTAssertEqual(session.tools.current, .pen)
        XCTAssertEqual(session.tools.color, .red)
        XCTAssertNil(session.attachmentPreview)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertEqual(original.strokes.count, 1)
        session.beginLasso()
        session.finishLoop(drawing: original, polygon: [], page: page, geometry: LassoSample.geometry)
        XCTAssertNil(session.attachmentPreview)
        XCTAssertEqual(session.tools.current, .pen)
    }

    func testTwoCardsShareNoMutableInk() throws {
        var cards = ChapterCards()
        let a = cards.upsert(CardSample.anchor(page: 0, book: "test"), action: .mark(.blue))
        let b = cards.upsert(CardSample.anchor(at: 28, page: 0, book: "test"), action: .mark(.pink))
        cards.update(a) { $0.conversation.draft = "再想一下" }
        let first = try LassoSample.attachment()
        cards = try AttachmentEditor.applying(.append(a, first), to: cards)
        cards = try AttachmentEditor.applying(.append(a, LassoSample.attachment(91)), to: cards)
        cards = try AttachmentEditor.applying(.append(b, first), to: cards)
        let originalA = try XCTUnwrap(cards[a]), originalB = try XCTUnwrap(cards[b])
        let originalID = try XCTUnwrap(originalA.attachments.first?.id)
        XCTAssertNotEqual(originalID, originalB.attachments.first?.id)
        var source = try PKDrawing(data: first.drawingData)
        source.strokes = []
        XCTAssertEqual(source.strokes.count, 0)
        let replacement = try LassoSample.attachment(84)
        let result = try AttachmentEditor.applying(.replace(a,originalID,replacement),to: cards)
        let updatedA = try XCTUnwrap(result[a])
        XCTAssertEqual(updatedA.id, originalA.id)
        XCTAssertEqual(updatedA.attachments.first?.id, originalID)
        XCTAssertEqual(updatedA.attachments.first?.drawingData, replacement.drawingData)
        XCTAssertEqual(updatedA.attachments.last, originalA.attachments.last)
        XCTAssertEqual(updatedA.conversation, originalA.conversation)
        XCTAssertEqual(updatedA.source, originalA.source)
        XCTAssertEqual(result[b]?.attachments, originalB.attachments)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(result[b]?.attachments.first?.drawingData)).strokes.count, 1)
        XCTAssertThrowsError(try AttachmentEditor.applying(.replace(a, UUID(), replacement),to: cards))
        XCTAssertThrowsError(try AttachmentEditor.applying(.append(UUID(), replacement),to: cards))
        XCTAssertThrowsError(try AttachmentEditor.applying(.append(a, LassoSample.attachment(book: "wrong")),to: cards))
    }

    func testNewHandwrittenCardSurvivesSourceEraseAndRelaunch() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book?.id)
        let original = try LassoSample.attachment(book: book)
        session.attachmentPreview = original
        try await session.commitAttachment(.create(original))
        XCTAssertNil(session.attachmentPreview)
        let card = try XCTUnwrap(session.record.cards.items.first)
        XCTAssertNil(card.source.text)
        XCTAssertEqual(card.source.page, original.page)
        XCTAssertEqual(card.source.region, original.region)
        _ = try await session.store.saveInk(DrawingSample.make(1), for: original.page)
        _ = try await session.store.saveInk(DrawingSample.make(2, empty: true), for: original.page)
        await session.flush()
        let other = ReaderSession(root: root.appending(path: "Books"))
        await other.restore()
        let restored = try XCTUnwrap(other.record.cards[card.id])
        XCTAssertEqual(restored.attachments.first?.drawingData,original.drawingData)
        let ink = try await other.store.loadInk(original.page)
        XCTAssertTrue(try PKDrawing(data: XCTUnwrap(ink?.drawingData)).strokes.isEmpty)
    }

    func testFailedReplaceKeepsPreviousValue() async throws {
        let flag = root.appending(path: "fail")
        let session = ReaderSession(root: root.appending(path: "Books"), writer: { data, url in
            if FileManager.default.fileExists(atPath: flag.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        })
        let controller = try await testReader(in: root, session: session)
        defer { controller.stop() }
        let book = try XCTUnwrap(session.book?.id)
        for y: CGFloat in [42, 64] {
            let ink = try LassoSample.attachment(y,book: book)
            session.attachmentPreview = ink
            try await session.commitAttachment(.create(ink))
        }
        await session.flush()
        let previous = session.record.cards
        XCTAssertEqual(previous.items.count, 2)
        let card = try XCTUnwrap(previous.items.first)
        let target = try XCTUnwrap(card.attachments.first?.id)
        let ink = try LassoSample.attachment(80,book: book)
        session.attachmentPreview = ink
        try Data().write(to: flag)
        do { try await session.commitAttachment(.replace(card.id, target, ink)); XCTFail("必须报告失败") } catch {}
        XCTAssertEqual(session.record.cards,previous)
        XCTAssertEqual(session.attachmentPreview?.id,ink.id)
        let afterFailure = try await session.store.loadRecord(book)
        XCTAssertEqual(afterFailure?.cards,previous)
        session.cancelAttachment()
        try FileManager.default.removeItem(at: flag)
        await session.retry()
        let afterRetry = try await session.store.loadRecord(book)
        XCTAssertEqual(afterRetry?.cards,previous)
        session.attachmentPreview = ink
        try await session.commitAttachment(.replace(card.id,target,ink))
        XCTAssertEqual(session.record.cards[card.id]?.attachments.first?.drawingData,ink.drawingData)
    }
}
