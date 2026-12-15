import Foundation

struct PageGeometry: Codable, Equatable, Sendable {
    let canvasToPage: CGAffineTransform
    let crop: CGRect
    let rotation: Int
    enum GeometryError: Error { case invalid }

    var valid: Bool {
        let t = canvasToPage
        return [t.a, t.b, t.c, t.d, t.tx, t.ty, crop.minX, crop.minY, crop.width, crop.height].allSatisfy(\.isFinite)
            && abs(t.a * t.d - t.b * t.c) > 0.0000001 && !crop.isEmpty
    }

    func map(to target: PageGeometry) throws -> CGAffineTransform {
        guard valid, target.valid else { throw GeometryError.invalid }
        return canvasToPage.concatenating(target.canvasToPage.inverted())
    }

    static func measuring(size: CGSize, crop: CGRect, rotation: Int, project: (CGPoint) -> CGPoint) throws -> PageGeometry {
        guard size.width > 0, size.height > 0 else { throw GeometryError.invalid }
        let origin = project(.zero)
        let x = project(CGPoint(x: size.width, y: 0))
        let y = project(CGPoint(x: 0, y: size.height))
        let matrix = CGAffineTransform(a: (x.x - origin.x) / size.width, b: (x.y - origin.y) / size.width,
                                       c: (y.x - origin.x) / size.height, d: (y.y - origin.y) / size.height,
                                       tx: origin.x, ty: origin.y)
        let result = PageGeometry(canvasToPage: matrix, crop: crop, rotation: rotation)
        guard result.valid else { throw GeometryError.invalid }
        return result
    }
}
