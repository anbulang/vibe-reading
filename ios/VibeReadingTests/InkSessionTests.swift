import XCTest
import PencilKit
@testable import VibeReading

@MainActor
final class InkSessionTests: XCTestCase {
    let start = PageKey(bookID: "book", index: 48)
    let next = PageKey(bookID: "book", index: 49)
    let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0,y: 0,width: 612,height: 792), rotation: 0)
    var page: InkPage { InkPage(revision: 1, geometry: geometry, drawingData: PKDrawing().dataRepresentation()) }

    func testInkBelongsToStartingPage() {
        let session = InkSession()
        let id = session.attach(start)
        XCTAssertTrue(session.accept(page, for: start, token: id))
        XCTAssertNotNil(session.snapshot(start))
        XCTAssertFalse(session.accept(page, for: next, token: id))
        XCTAssertNil(session.snapshot(next))
    }

    func testRecycledViewCannotWriteAnotherPage() {
        let session = InkSession()
        let old = session.attach(start)
        let current = session.attach(start)
        XCTAssertFalse(session.accept(page, for: start, token: old))
        XCTAssertTrue(session.accept(page, for: start, token: current))
        XCTAssertFalse(session.accept(page, for: start, token: current))
    }
}
