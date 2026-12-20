import XCTest
@testable import VibeReading

final class PageGeometryTests: XCTestCase {
    private let crop = CGRect(x: 12, y: 28, width: 612, height: 792)
    private var source: PageGeometry {
        PageGeometry(canvasToPage: .init(a: 1, b: 0, c: 0, d: -1, tx: 12, ty: 820), crop: crop, rotation: 0)
    }

    func testKnownCornersAndRoundTrips() throws {
        let transforms: [(CGAffineTransform, CGPoint)] = [
            (source.canvasToPage, CGPoint(x: 72,y: 98)),
            (.init(a: 0, b: 1, c: 1, d: 0, tx: 12, ty: 28), CGPoint(x: 694,y: 72)),
            (.init(a: -1,b: 0,c: 0,d: 1,tx: 624,ty: 28), CGPoint(x: 540,y: 694)),
            (.init(a: 0,b: -1,c: -1,d: 0,tx: 624,ty: 820), CGPoint(x: 98,y: 540))
        ]
        for (rotation, pair) in transforms.enumerated() {
            for scale: CGFloat in [1, 2, 3] {
                let matrix = pair.0.scaledBy(x: 1 / scale, y: 1 / scale)
                let target = PageGeometry(canvasToPage: matrix, crop: crop, rotation: rotation * 90)
                let transform = try source.map(to: target)
                let mapped = CGPoint(x: 72,y: 98).applying(transform)
                XCTAssertEqual(mapped.x, pair.1.x * scale, accuracy: 0.5)
                XCTAssertEqual(mapped.y, pair.1.y * scale, accuracy: 0.5)
                for p in [CGPoint(x: 72,y: 98), CGPoint(x: 540,y: 27), CGPoint(x: 303,y: 709), .zero] {
                    let result = p.applying(transform).applying(try target.map(to: source))
                    XCTAssertLessThanOrEqual(hypot(result.x - p.x, result.y - p.y), 0.5)
                }
            }
        }
    }

    func testRejectsSingularMap() {
        let bad = PageGeometry(canvasToPage: .init(scaleX: 0, y: 4), crop: crop, rotation: 0)
        XCTAssertThrowsError(try source.map(to: bad))
        XCTAssertThrowsError(try bad.map(to: source))
    }

    func testDeriveTransformFromThreeProjectedPoints() throws {
        let g = try PageGeometry.measuring(size: CGSize(width: 306, height: 396), crop: crop, rotation: 0) {
            CGPoint(x: 12 + 2 * $0.x, y: 820 - 2 * $0.y)
        }
        XCTAssertEqual(CGPoint(x: 4, y: 10).applying(g.canvasToPage), CGPoint(x: 20, y: 800))
    }
}
