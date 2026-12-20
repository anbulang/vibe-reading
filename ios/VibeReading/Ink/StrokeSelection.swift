import PencilKit

enum StrokeSelection {
    static func indices(in drawing: PKDrawing, polygon: [CGPoint], geometry: PageGeometry) -> IndexSet {
        guard geometry.valid, polygon.count >= 3, polygon.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return [] }
        let path = CGMutablePath()
        path.addLines(between: polygon)
        path.closeSubpath()
        let box = path.boundingBoxOfPath
        var result = IndexSet()
        for (index, stroke) in drawing.strokes.enumerated() where box.intersects(stroke.renderBounds) {
            if contains(stroke, geometry: geometry, loop: path) { result.insert(index) }
        }
        return result
    }

    /// 笔画路径先转到画布，再转到 PDF 页。只用采样判断命中，复制时仍用原始 PKStroke。
    static func contains(_ stroke: PKStroke, geometry: PageGeometry, loop: CGPath? = nil) -> Bool {
        guard geometry.valid, let first = stroke.path.first, let last = stroke.path.last else { return false }
        let projection = stroke.transform.concatenating(geometry.canvasToPage)
        // 矩阵范数上界兼容非等比缩放，采样间隔在 PDF 中最长 2 pt。
        let scale = hypot(hypot(projection.a, projection.b), hypot(projection.c, projection.d))
        guard scale > 0, scale.isFinite else { return false }
        func inside(_ point: PKStrokePoint) -> Bool {
            let local = point.location.applying(stroke.transform)
            guard geometry.crop.contains(local.applying(geometry.canvasToPage)) else { return false }
            return loop?.contains(local, using: .evenOdd) ?? true
        }
        guard inside(first), inside(last) else { return false }
        if stroke.path.count == 1 { return true }
        return stroke.path.interpolatedPoints(by: .distance(2 / scale)).allSatisfy(inside)
    }
}
