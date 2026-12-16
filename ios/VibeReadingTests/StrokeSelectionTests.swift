import XCTest
import PencilKit
@testable import VibeReading

enum LassoSample {
    static let square = [CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 20), CGPoint(x: 100, y: 100), CGPoint(x: 20, y: 100)]
    static let geometry = DrawingSample.geometry
    static let page = PageKey(bookID: "test", index: 0)

    static func stroke(_ points: [CGPoint], transform: CGAffineTransform = .identity) -> PKStroke {
        let controls = points.enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) / 30, size: .init(width: 3, height: 3),
                          opacity: 1, force: 0.4, azimuth: 0.7, altitude: 0.8)
        }
        return PKStroke(ink: PKInk(.pen, color: .red), path: PKStrokePath(controlPoints: controls, creationDate: .now),
                        transform: transform, mask: nil)
    }

    static func attachment(_ y: CGFloat = 70, book: String = "test") throws -> InkAttachment {
        let drawing = PKDrawing(strokes: [DrawingSample.stroke(y: y), DrawingSample.stroke(y: 220)])
        return try InkAttachment.copy(from: drawing, indices: IndexSet(integer: 0),
                                      page: .init(bookID: book, index: 0), geometry: geometry)
    }
}

final class StrokeSelectionTests: XCTestCase {
    func testWholeStrokesOnly() {
        let internalStroke = DrawingSample.stroke()
        let crossing = DrawingSample.stroke(x: 65)
        let shifted = LassoSample.stroke([.init(x: 55, y: 55), .init(x: 65, y: 55)],
                                         transform: .init(translationX: 60, y: 0))
        let dot = LassoSample.stroke([.init(x: 48, y: 44)])
        let drawing = PKDrawing(strokes: [internalStroke, crossing, shifted, dot])
        let match = StrokeSelection.indices(in: drawing, polygon: LassoSample.square, geometry: LassoSample.geometry)
        XCTAssertEqual(match, IndexSet([0, 3]))
    }

    func testConcaveLoopRejectsLineWithBothEndsInside() {
        let shape: [CGPoint] = [.init(x: 0,y: 0),.init(x: 100,y: 0),.init(x: 100,y: 100),.init(x: 60,y: 100),
                                .init(x: 60,y: 35),.init(x: 40,y: 35),.init(x: 40,y: 100),.init(x: 0,y: 100)]
        let drawing = PKDrawing(strokes: [LassoSample.stroke([.init(x: 25,y: 66),.init(x: 80,y: 66)])])
        XCTAssertTrue(StrokeSelection.indices(in: drawing,polygon: shape,geometry: LassoSample.geometry).isEmpty)
        XCTAssertTrue(StrokeSelection.indices(in: drawing,polygon: [],geometry: LassoSample.geometry).isEmpty)
    }

    func testOffPageStrokeRejected() {
        let right = CGPoint(x: 84, y: 55), left = CGPoint(x: 38, y: 55)
        let drawing = PKDrawing(strokes: [LassoSample.stroke([left,right])])
        let crop = CGRect(x: 0, y: 0, width: 140, height: 160)
        let geometry = PageGeometry(canvasToPage: .init(scaleX: 2, y: 2), crop: crop, rotation: 0)
        XCTAssertTrue(StrokeSelection.indices(in: drawing, polygon: LassoSample.square, geometry: geometry).isEmpty)
        XCTAssertThrowsError(try InkAttachment.copy(from: drawing, indices: IndexSet(integer: 0), page: LassoSample.page,
                                                   geometry: geometry))
    }

    func testCopyKeepsPencilAttributes() throws {
        var stroke = DrawingSample.stroke()
        stroke.transform = CGAffineTransform(translationX: 4,y: 8)
        let drawing = PKDrawing(strokes: [stroke, DrawingSample.stroke(x: 300)])
        let value = try InkAttachment.copy(from: drawing, indices: IndexSet(integer: 0),
                                           page: LassoSample.page, geometry: LassoSample.geometry)
        let copy = try PKDrawing(data: value.drawingData)
        XCTAssertEqual(copy.strokes.count, 1)
        let saved = try XCTUnwrap(copy.strokes.first)
        XCTAssertEqual(saved.transform, stroke.transform)
        XCTAssertEqual(saved.path.count, stroke.path.count)
        XCTAssertEqual(saved.ink.inkType, .pencil)
        XCTAssertEqual(saved.ink.color.cgColor.components?.prefix(3).last ?? 0, 1, accuracy: 0.01)
        XCTAssertTrue(value.region.contains(CGPoint(x: 45, y: 78)))
        XCTAssertFalse(value.region.contains(CGPoint(x: 300, y: 70)))
        for (a, b) in zip(saved.path, stroke.path) {
            XCTAssertEqual(a.location, b.location)
            XCTAssertEqual(a.force, b.force, accuracy: 0.001)
            XCTAssertEqual(a.altitude, b.altitude, accuracy: 0.001)
            XCTAssertEqual(sin(a.azimuth - b.azimuth), 0, accuracy: 0.001)
        }
    }
}
