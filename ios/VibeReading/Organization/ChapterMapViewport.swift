import Foundation

/// 以当前屏幕中心对应的画布点保存视口。画布可跨过原点，拖动只转换向量。
struct ChapterMapViewport: Equatable, Sendable {
    private(set) var scale: CGFloat = 1
    private(set) var bounds: CGRect = .zero
    private(set) var size: CGSize = .zero
    private var center: CGPoint = .zero

    private var fitScale: CGFloat {
        min(1, size.width / bounds.width, size.height / bounds.height)
    }

    init(bounds: CGRect, size: CGSize) {
        update(bounds: bounds, size: size)
    }

    /// 分屏或刷新布局时，全景保持全景，局部视图尽量留在同一位置。
    mutating func update(bounds: CGRect, size: CGSize) {
        let fitting = self.bounds.isEmpty || scale == fitScale
        let extent = CGSize(width: max(1, safe(bounds.width)), height: max(1, safe(bounds.height)))
        self.bounds = CGRect(origin: CGPoint(x: safe(bounds.minX), y: safe(bounds.minY)), size: extent)
        self.size = CGSize(width: max(1, safe(size.width)), height: max(1, safe(size.height)))
        if fitting { fit() } else { focus(on: center, scale: scale) }
    }

    mutating func fit() {
        scale = fitScale
        center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    mutating func focus(on point: CGPoint, scale: CGFloat = 1) {
        self.scale = scale.isFinite ? min(4, max(fitScale, scale)) : self.scale
        let dx = max(0, (bounds.width - size.width / self.scale) / 2)
        let dy = max(0, (bounds.height - size.height / self.scale) / 2)
        center = CGPoint(x: min(bounds.midX + dx, max(bounds.midX - dx, safe(point.x))),
                         y: min(bounds.midY + dy, max(bounds.midY - dy, safe(point.y))))
    }

    /// 触点使用视口内的屏幕坐标。仅在遇到平移边界时允许触点漂移。
    mutating func zoom(to scale: CGFloat, at point: CGPoint) {
        guard scale.isFinite, point.x.isFinite, point.y.isFinite else { return }
        let anchor = canvasPoint(point)
        let target = min(4, max(fitScale, scale))
        let x = anchor.x - (safe(point.x) - size.width / 2) / target
        let y = anchor.y - (safe(point.y) - size.height / 2) / target
        focus(on: CGPoint(x: x, y: y), scale: target)
    }

    mutating func pan(by delta: CGSize) {
        let distance = canvasDelta(delta)
        focus(on: CGPoint(x: center.x - distance.width, y: center.y - distance.height), scale: scale)
    }

    func screenPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (safe(point.x) - center.x) * scale + size.width / 2,
                y: (safe(point.y) - center.y) * scale + size.height / 2)
    }

    func canvasPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (safe(point.x) - size.width / 2) / scale + center.x,
                y: (safe(point.y) - size.height / 2) / scale + center.y)
    }

    func canvasDelta(_ delta: CGSize) -> CGSize {
        CGSize(width: safe(delta.width) / scale, height: safe(delta.height) / scale)
    }

    // 高于可保存位移数个数量级，避免异常输入经极小全景倍率放大时溢出。
    private func safe(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(1e12, max(-1e12, value)) : 0
    }
}
