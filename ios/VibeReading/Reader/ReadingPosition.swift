import Foundation

struct ReadingPosition: Codable, Equatable, Sendable {
    let pageIndex: Int
    let pagePoint: CGPoint
    let fitRatio: CGFloat

    var isValid: Bool {
        pageIndex >= 0 && pagePoint.x.isFinite && pagePoint.y.isFinite && fitRatio.isFinite && fitRatio > 0
    }

    func scale(fit: CGFloat, maximum: CGFloat) -> CGFloat {
        min(maximum, fit * max(1, fitRatio))
    }

    func clamped(to box: CGRect) -> CGPoint {
        CGPoint(x: min(box.maxX,max(box.minX,pagePoint.x)), y: min(box.maxY,max(box.minY,pagePoint.y)))
    }
}
