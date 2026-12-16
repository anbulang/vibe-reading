import XCTest
import PDFKit
@testable import VibeReading

@MainActor
private final class SelectionPan: UIPanGestureRecognizer {
    var phase: UIGestureRecognizer.State = .possible
    var point = CGPoint.zero
    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
    override func location(in view: UIView?) -> CGPoint { point }
}

@MainActor
final class SelectionControllerTests: XCTestCase {
    func testPencilLiftHighlightsOnceWithoutInterruptingReading() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let word = try XCTUnwrap(doc.findString("window", withOptions: []).last(where: { $0.pages.first === page }))
        let rect = reader.pdf.convert(word.bounds(for: page), from: page)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let id = UUID()
        selection.sample(.began(id, point, 0, nil))
        selection.advance(id, time: 350)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        selection.sample(.ended(id, point))
        selection.sample(.ended(id, point))
        let mark = try XCTUnwrap(session.record.cards.items.first)
        XCTAssertEqual(mark.highlight, .yellow)
        XCTAssertEqual(mark.source.text?.quote, "window")
        XCTAssertNil(mark.chat)
        XCTAssertEqual(selection.temporary?.key, mark.source.text?.key)
        XCTAssertFalse(session.showsSidebar)
        selection.cancel()
        await session.flush()
        let restored = ReaderSession(root: root.appending(path: "Books"))
        await restored.restore()
        XCTAssertEqual(restored.record.cards.items, [mark])
        XCTAssertFalse(restored.showsSidebar)
    }

    func testSelectionInterruptionsAndRepeatedColorChoices() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        func point(_ text: String) throws -> CGPoint {
            let match = try XCTUnwrap(doc.findString(text, withOptions: []).first)
            let rect = reader.pdf.convert(match.bounds(for: page), from: page)
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        let start = try point("window")
        let other = try point("tokens")
        let interrupted = UUID()
        selection.sample(.began(interrupted, start, 0, nil))
        selection.sample(.cancelled)
        selection.sample(.ended(interrupted, start))
        let outside = CGPoint(x: -100, y: -100)
        let skippedMove = UUID()
        selection.sample(.began(skippedMove, start, 0, nil))
        selection.sample(.ended(skippedMove, outside))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        let crossed = UUID()
        selection.sample(.began(crossed, start, 100, nil))
        selection.sample(.moved(crossed, outside, 160, nil))
        selection.sample(.ended(crossed, outside))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.activeCardID)

        func select(_ point: CGPoint) {
            let token = UUID()
            selection.sample(.began(token, point, 200, nil))
            selection.sample(.ended(token, point))
        }
        select(start)
        let first = try XCTUnwrap(session.record.cards.items.first?.id)
        session.changeHighlight(.pink, on: first)
        select(other)
        select(start)
        XCTAssertEqual(session.record.cards[first]?.displayHighlight, .pink)
        XCTAssertEqual(session.record.cards.items.filter { $0.id != first }.map(\.highlight), [.yellow])
        XCTAssertFalse(session.showsSidebar)
        await session.flush()
    }

    func testExtendingFreshMarkOffPageRestoresOriginalBeforeExplaining() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let line = try XCTUnwrap(doc.findString("A window moves along a sequence of tokens.", withOptions: []).first)
        let rect = reader.pdf.convert(line.bounds(for: page), from: page)
        let origin = CGPoint(x: rect.minX + 3, y: rect.midY)
        let selection = reader.selection, token = UUID()
        selection.sample(.began(token, origin, 0, nil))
        selection.sample(.ended(token, origin))
        let original = try XCTUnwrap(reader.session.record.cards.items.first)
        let handle = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionHandle }.first { !$0.isStart })
        let pan = SelectionPan()
        pan.phase = .began
        handle.onPan?(pan)
        pan.phase = .changed
        pan.point = CGPoint(x: rect.maxX - 3, y: rect.midY)
        handle.onPan?(pan)
        XCTAssertNotEqual(selection.temporary?.key, original.source.text?.key)
        pan.point = CGPoint(x: reader.pdf.bounds.maxX + 30, y: rect.midY)
        handle.onPan?(pan)
        pan.phase = .ended
        handle.onPan?(pan)
        selection.perform(.explain)
        XCTAssertEqual(reader.session.activeCardID, original.id)
        XCTAssertEqual(reader.session.record.cards.items.map(\.id), [original.id])
        XCTAssertEqual(reader.session.record.cards[original.id]?.source, original.source)
        await reader.session.flush()
    }

    func testMultiLineExplanationShowsOneStarAndRespectsReaderColor() {
        var anchor = CardSample.anchor()
        anchor.rects.append(CGRect(x: 72, y: 421, width: 198, height: 20))
        var card = ReadingCard(id: UUID(), source: .text(anchor), highlight: .yellow)
        card.conversation.messages = [.init(role: .assistant, text: "先从输入开始看。")]
        let layer = HighlightLayer()
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 612, height: 792), rotation: 0)
        layer.show([card], on: anchor.page, geometry: geometry, activeID: nil, page: nil)
        XCTAssertEqual(layer.marks.map(\.color), [.aurora, .aurora])
        XCTAssertEqual(layer.marks.map(\.sparkle), [true, false])
        card.highlight = .green
        layer.show([card], on: anchor.page, geometry: geometry, activeID: nil, page: nil)
        XCTAssertEqual(layer.marks.map(\.color), [.green, .green])
        XCTAssertEqual(layer.marks.map(\.sparkle), [true, false])
        var cards = ChapterCards()
        cards.insert(card)
        cards.removeHighlight(card.id)
        layer.show(cards.items, on: anchor.page, geometry: geometry, activeID: card.id, page: nil)
        XCTAssertTrue(layer.marks.isEmpty)
    }

    func testReaderModesAndSelectionCommit() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let line = try XCTUnwrap(doc.findString("window", withOptions: []).last(where: { $0.pages.first === page }))
        let rect = reader.pdf.convert(line.bounds(for: page), from: page)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        XCTAssertTrue(selection.beginSelection(at: point))
        session.tools.choose(.pencil)
        reader.refreshTools()
        selection.perform(.mark(.yellow))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertFalse(selection.beginSelection(at: point))
        session.tools.choose(.select)
        reader.refreshTools()
        XCTAssertTrue(selection.beginSelection(at: point))
        selection.perform(.mark(.green))
        let marked = try XCTUnwrap(session.record.cards.items.first)
        XCTAssertEqual(marked.source.text?.quote,"window")
        XCTAssertFalse(session.showsSidebar)
        XCTAssertNil(session.activeCardID)
        XCTAssertTrue(selection.beginSelection(at: point))
        selection.perform(.explain)
        XCTAssertEqual(marked.id, session.activeCardID)
        XCTAssertEqual(session.record.cards.items.count,1)
        XCTAssertEqual(session.tools.activity, .idle)
        await session.flush()
        let restored = ReaderSession(root: root.appending(path: "Books"))
        await restored.restore()
        XCTAssertEqual(restored.record.cards.items.map(\.id), [marked.id])
        XCTAssertEqual(restored.record.cards.items.first?.highlight,.green)
        reader.go(toPage: 2)
        XCTAssertTrue(session.chapterItems.isEmpty)
    }

    func testMenuUsesNearbyWhitespaceInsteadOfObscuringHeading() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        reader.view.frame.size.width = 767
        reader.view.setNeedsLayout()
        reader.view.layoutIfNeeded()
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let heading = try XCTUnwrap(doc.findString("A sliding window", withOptions: []).first)
        let line = try XCTUnwrap(doc.findString("A window moves along a sequence of tokens.", withOptions: []).first)
        let titleRect = reader.pdf.convert(heading.bounds(for: page), from: page)
        let rect = reader.pdf.convert(line.bounds(for: page), from: page)
        let tip = CGPoint(x: rect.maxX - 2, y: rect.midY)
        XCTAssertTrue(reader.selection.beginSelection(at: tip))
        let menu = try XCTUnwrap(reader.selection.proposedMenu)
        XCTAssertFalse(menu.frame.intersects(titleRect.insetBy(dx: -4, dy: -4)), "\(menu.frame) \(titleRect)")
        XCTAssertFalse(menu.frame.intersects(rect))
        XCTAssertTrue(reader.selection.visible.contains(menu.frame))
    }

    func testMenuAvoidsOnlyOverlappingSidebar() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        reader.view.frame.size.width = 750
        reader.view.layoutIfNeeded()
        reader.session.showsSidebar = true
        reader.sidebarOverlap = 0
        XCTAssertEqual(reader.selection.visible.width, 750, accuracy: 1)
        reader.sidebarOverlap = 320
        XCTAssertEqual(reader.selection.visible.width, 430, accuracy: 1)
    }

    func testCancelHasNoEffects() {
        let session = ReaderSession()
        let selection = SelectionController()
        selection.temporary = CardSample.anchor()
        selection.cancel()
        XCTAssertNil(selection.temporary)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.activeCardID)
    }

    func testBrokenIdentifierKeepsLineRects() throws {
        let fragments = [CGRect(x:10,y:42,width:32,height:12),CGRect(x:45,y:42,width:49,height:12)]
        let anchor = try XCTUnwrap(TextAnchor.make(page:.init(bookID:"book",index:1),
                                                   ranges:[.init(location:0,length:5),.init(location:6,length:5)],
                                                   rects:fragments,quote:"input\nchunk",source:"input\nchunk"))
        XCTAssertEqual(anchor.quote, "input\nchunk")
        XCTAssertTrue(anchor.needsReview)
        XCTAssertEqual(anchor.rects,fragments)
    }

    func testCrossPageAndMissingText() throws {
        let document = try XCTUnwrap(PDFDocument(data:SamplePDF.make()))
        let page = try XCTUnwrap(document.page(at:0))
        let text = try XCTUnwrap(page.string) as NSString
        let range = text.range(of:"stride")
        let selected = try XCTUnwrap(page.selection(for:range))
        let controller = SelectionController()
        controller.temporary = try XCTUnwrap(controller.anchor(from:selected,in:document,bookID:"test"))
        XCTAssertFalse(controller.mayExtend(to:.init(bookID:"test",index:1)))
        XCTAssertEqual(controller.temporary?.quote,"stride")
        XCTAssertNil(controller.anchor(from: PDFSelection(document:document),in:document,bookID:"test"))
        let secondPage = try XCTUnwrap(document.page(at:1))
        selected.add(try XCTUnwrap(secondPage.selection(for:range)))
        XCTAssertNil(controller.anchor(from:selected, in:document, bookID:"test"))
    }

    func testAnchorRoundTripOnRotatedCrop() throws {
        let doc = try XCTUnwrap(PDFDocument(data:SamplePDF.make()))
        let page = try XCTUnwrap(doc.page(at:0))
        page.setBounds(CGRect(x:12,y:28,width:579,height:740),for:.cropBox)
        page.rotation = 90
        let matches = doc.findString("stride",withOptions:[])
        let controller = SelectionController()
        let first = try XCTUnwrap(controller.anchor(from:matches[0],in:doc,bookID:"A"))
        let second = try XCTUnwrap(controller.anchor(from:matches[1],in:doc,bookID:"A"))
        XCTAssertNotEqual(first.key,second.key)
        XCTAssertNotEqual(first.rects,second.rects)
        XCTAssertTrue(first.matches(page))
        var broken = first
        broken.quote = "not this passage"
        XCTAssertFalse(broken.matches(page))
        XCTAssertEqual(first.rects,broken.rects)
    }
}
