import CoreGraphics

extension ChapterMapLayout.Branch {
    // 只存几何参数，保持布局为 Sendable。绘图时无需再次查询障碍物。
    enum Shape: Sendable {
        case header(CGPoint, CGPoint)
        case rounded
        case polyline
    }

    mutating func connectHeader(_ header: CGRect, to topic: CGRect,
                                frames: [ChapterMap.Node: CGRect], relations: [ChapterMapLayout.Relation]) {
        let start = CGPoint(x: topic.midX, y: topic.maxY)
        let end = CGPoint(x: header.midX, y: header.minY)
        guard end.y - start.y >= 16, end.x != start.x else { return }
        // 控制点都在首尾之间。包围框加上线宽留白，可保守排除侵入通道的卡或标签。
        let span = CGRect(x: min(start.x, end.x), y: start.y,
                          width: abs(end.x - start.x), height: end.y - start.y).insetBy(dx: -2, dy: -2)
        guard !frames.contains(where: { $0.key != to && span.intersects($0.value) }),
              !relations.contains(where: { span.intersects($0.label) }) else { return }
        shape = .header(start, end)
    }

    var stroke: CGPath {
        let path = CGMutablePath()
        switch shape {
        case let .header(start, end):
            let middle = (start.y + end.y) / 2
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: start.x, y: middle),
                          control2: CGPoint(x: end.x, y: middle))
        case .rounded:
            roundCorners(in: path)
        case .polyline:
            path.addLines(between: points)
        }
        return path
    }

    // 直角的二次曲线距较近的一条原线至多为切距的 1/4（中点）。
    // 8 点切距最多内移 2 点，加上半线宽仍在网格的 4 点留白内。
    private static let trim: CGFloat = 8
    static let cornerInset = trim / 4

    private func roundCorners(in path: CGMutablePath) {
        guard let first = points.first, let last = points.last else { return }
        path.move(to: first)
        for index in points.indices.dropFirst().dropLast() {
            let a = points[index - 1], b = points[index], c = points[index + 1]
            guard a != b, b != c, (a.x == b.x && b.y == c.y) || (a.y == b.y && b.x == c.x) else {
                path.addLine(to: b)
                continue
            }
            func tangent(toward p: CGPoint) -> CGPoint {
                let dx = p.x - b.x, dy = p.y - b.y
                let factor = min(0.5, Self.trim / max(abs(dx), abs(dy)))
                return CGPoint(x: b.x + dx * factor, y: b.y + dy * factor)
            }
            path.addLine(to: tangent(toward: a))
            path.addQuadCurve(to: tangent(toward: c), control: b)
        }
        path.addLine(to: last)
    }
}
