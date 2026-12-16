import XCTest
import PDFKit
@testable import VibeReading

@MainActor
final class SelectionControllerTests: XCTestCase {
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
        XCTAssertTrue(session.showsSidebar)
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
