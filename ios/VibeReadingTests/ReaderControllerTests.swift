import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ReaderControllerTests: XCTestCase {
    func testCitationValidatesHistoricalPageBeforeMovingAndPreservesTheOpenCard() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString), pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let document = try XCTUnwrap(reader.pdf.document)
        let book = try XCTUnwrap(session.book)
        let matches = document.findString("The targets are shifted by one token.", withOptions: [])
        XCTAssertEqual(matches.count, 5)
        let anchors = try matches.map { try XCTUnwrap(reader.selection.anchor(from: $0, in: document, bookID: book.id)) }
        let id = session.record.cards.upsert(anchors[0], action: .mark(.yellow))
        session.record.cards.update(id) { $0.conversation.append(.assistant, text: "原有回答", quote: anchors[0].quote) }
        session.openExplanation(cardID: id)
        session.setDraft("待发送", cardID: id)
        var stale = anchors[1]
        stale.rects[0].origin.y += 4
        XCTAssertFalse(reader.locateCitation(stale))
        XCTAssertEqual(session.page, 0)
        XCTAssertTrue(reader.locateCitation(anchors[1]))
        let second = try XCTUnwrap(document.page(at: 1))
        try await waitForCurrentPage(second, in: reader)
        XCTAssertTrue(reader.pdf.currentPage === second)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "待发送")
        XCTAssertEqual(session.record.cards[id]?.source.text, anchors[0])
        XCTAssertEqual(session.record.cards[id]?.conversation.messages.count, 1)
        await session.flush()
    }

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

    func testWritingKeepsOnePencilInteractionWithoutHoverPreview() {
        let reader = ReaderController(session: ReaderSession(root: URL.temporaryDirectory.appending(path: UUID().uuidString)))
        reader.loadViewIfNeeded()
        reader.session.tools.choose(.pencil)
        reader.refreshTools()
        reader.refreshTools()
        let pencilOnly = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        let previews = reader.pdf.gestureRecognizers?.filter {
            $0 is UIHoverGestureRecognizer && $0.allowedTouchTypes == pencilOnly
        }
        XCTAssertEqual(previews?.count, 0, "落笔前不在纸面上加笔尖悬停圆点")
        XCTAssertEqual(reader.view.interactions.filter { $0 is UIPencilInteraction }.count, 1)
        reader.stop()
        XCTAssertFalse(reader.view.interactions.contains { $0 is UIPencilInteraction })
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

    func testFitRatioUsesTopAnchorEvenWhenNextWiderPageIsCurrent() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let pdf = reader.pdf
        let cover = try XCTUnwrap(pdf.document?.page(at: 0))
        let wide = try XCTUnwrap(pdf.document?.page(at: 1))
        wide.rotation = 90
        pdf.layoutDocumentView()
        pdf.scaleFactor = pdf.bounds.width / 612 * 2
        pdf.go(to: PDFDestination(page: cover, at: CGPoint(x: 0, y: 75)))
        pdf.layoutIfNeeded()
        let top = CGPoint(x: pdf.bounds.midX, y: pdf.bounds.minY)
        XCTAssertTrue(pdf.page(for: top, nearest: false) === cover)
        let center = CGPoint(x: pdf.bounds.midX, y: pdf.bounds.midY)
        XCTAssertTrue(pdf.page(for: center, nearest: false) === wide)
        try await waitForCurrentPage(wide, in: reader)
        XCTAssertTrue(pdf.currentPage === wide)
        XCTAssertEqual(reader.session.page, 1)
        XCTAssertTrue(pdf.page(for: top, nearest: false) === cover)
        reader.captureState()
        let position = try XCTUnwrap(reader.session.record.position)
        XCTAssertEqual(position.pageIndex, 0)
        XCTAssertEqual(position.fitRatio, 2, accuracy: 0.01)
        await reader.session.flush()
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

    func testMarkInNextChapterCannotRedirectWritingUndoToNeighbor() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString), pages: 5)
        defer { reader.stop() }
        let session = reader.session, pdf = reader.pdf
        let doc = try XCTUnwrap(pdf.document)
        let current = try XCTUnwrap(doc.page(at: 1))
        let neighbor = try XCTUnwrap(doc.page(at: 2))
        pdf.go(to: PDFDestination(page: current, at: CGPoint(x: 0, y: 380)))
        pdf.layoutIfNeeded()
        XCTAssertTrue(pdf.currentPage === current)
        let word = try XCTUnwrap(doc.findString("Moving", withOptions: []).first { $0.pages.first === neighbor })
        XCTAssertTrue(pdf.bounds.intersects(pdf.convert(word.bounds(for: neighbor), from: neighbor)))
        let anchor = try XCTUnwrap(reader.selection.anchor(from: word, in: doc, bookID: XCTUnwrap(reader.bookID)))
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: anchor))
        XCTAssertEqual(session.page, 1, "新建邻章标记不能改动实际页码")
        session.focusMark(id, existing: true)
        XCTAssertEqual(session.page, 1, "原文点回卡片也不能改动实际页码")
        XCTAssertEqual(session.chapterItems.map(\.id), [id], "仍能找回邻章卡片")

        session.tools.choose(.pen)
        reader.refreshTools()
        XCTAssertEqual(session.page, 1, "书写模式的页码应与 PDF 当前页相符")
        XCTAssertTrue(session.chapterItems.isEmpty, "退出选文后应恢复当前章")
        let provider = reader.overlays
        let here = try XCTUnwrap(provider.pdfView(pdf, overlayViewFor: current) as? InkCanvas)
        let next = try XCTUnwrap(provider.pdfView(pdf, overlayViewFor: neighbor) as? InkCanvas)
        let a = try XCTUnwrap(here.canvas.undoManager)
        let b = try XCTUnwrap(next.canvas.undoManager)
        for manager in [a, b] {
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            manager.registerUndo(withTarget: manager) { _ in }
            manager.endUndoGrouping()
        }
        provider.undo(redo: false)
        XCTAssertFalse(a.canUndo)
        XCTAssertTrue(b.canUndo)
        XCTAssertNotNil(session.record.cards[id])
        session.tools.choose(.select)
        reader.refreshTools()
        // 回到第 2 页页首时，PDFKit 的当前页没有变化，未必会再发翻页通知。
        reader.go(toPage: 1)
        pdf.layoutIfNeeded()
        await session.flush()
        XCTAssertEqual(session.page, 1)
        XCTAssertTrue(session.chapterItems.isEmpty)
        XCTAssertNil(session.focusedCardID)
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
            // 两页各放一个有重做操作的标记，只检查控制器选择哪一页的撤销栈。
            manager.registerUndo(withTarget: manager) { stack in
                stack.registerUndo(withTarget: stack) { _ in }
            }
            manager.endUndoGrouping()
        }
        XCTAssertTrue(pdf.currentPage === doc.page(at: 0))
        provider.undo(redo: false)
        XCTAssertFalse(currentUndo.canUndo)
        XCTAssertTrue(currentUndo.canRedo)
        XCTAssertTrue(neighborUndo.canUndo)
        XCTAssertFalse(neighborUndo.canRedo)
        reader.go(toPage: 1)
        XCTAssertTrue(pdf.currentPage === doc.page(at: 1))
        provider.undo(redo: true)
        XCTAssertTrue(currentUndo.canRedo, "邻页没有可重做的操作时，不能取另一页的笔画")
        reader.go(toPage: 0)
        XCTAssertTrue(pdf.currentPage === doc.page(at: 0))
        a.canvas.tool = PKInkingTool(.pen, color: .green)
        a.canvasViewDidBeginUsingTool(a.canvas)
        a.canvasViewDidEndUsingTool(a.canvas)
        XCTAssertTrue(a.awaitingInk)
        provider.undo(redo: true)
        XCTAssertTrue(currentUndo.canRedo, "等待末笔保存时不应改动撤销栈")
        a.cancelPencil()
        provider.undo(redo: true)
        XCTAssertFalse(currentUndo.canRedo)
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
