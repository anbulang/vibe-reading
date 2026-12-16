import Foundation

enum Choice: Equatable { case mark, explain }

struct MenuFrames {
    let frame: CGRect
    func choice(at point: CGPoint) -> Choice? {
        guard frame.contains(point) else { return nil }
        return point.x < frame.midX ? .mark : .explain
    }

    static func place(near tip: CGPoint, avoiding text: CGRect, inside visible: CGRect,
                      coversText: (CGRect) -> Bool = { _ in false }) -> Self? {
        let width: CGFloat = 210, height: CGFloat = 50
        let box = visible.insetBy(dx: 8, dy: 8)
        guard box.width >= width, box.height >= height else { return nil }
        let avoid = text.union(CGRect(origin: tip, size: CGSize(width: 1, height: 1))).insetBy(dx: -15, dy: -18)
        var nearest: Self?
        // 先找选段上方的空白，再试下方。整页都是正文时仍靠近笔尖。
        for y in [avoid.minY - height, avoid.maxY] {
            for offset in [width / 2, 28, width - 28] {
                let x = min(box.maxX - width, max(box.minX, tip.x - offset))
                let rect = CGRect(x: x, y: y, width: width, height: height)
                guard box.contains(rect) else { continue }
                if nearest == nil { nearest = Self(frame: rect) }
                if !coversText(rect) { return Self(frame: rect) }
            }
        }
        return nearest
    }

    static func tapOnly(in visible: CGRect, near tip: CGPoint) -> Self {
        let width = min(210, max(88, visible.width - 12))
        let y = tip.y < visible.midY ? visible.maxY - 58 : visible.minY + 8
        return Self(frame: CGRect(x: visible.midX - width / 2, y: y, width: width, height: 50))
    }
}

enum ChoiceEvent {
    case begin(UUID, CGPoint, Int, CGFloat?)
    case move(UUID, CGPoint, Int, CGFloat?)
    case tick(UUID, Int, MenuFrames?)
    case end(UUID, CGPoint)
    case cancel
}
enum ChoiceEffect: Equatable {
    case none, show, drag, preview(Choice?), keep, finishSelection, commit(Choice), cancel
}

struct PencilChoiceState {
    static let dwell = 350
    static let pressureDwell = 80
    static let increase: CGFloat = 0.15
    static let radius: CGFloat = 6

    private var id: UUID?
    private var origin = CGPoint.zero
    private var since = 0
    private var lastTime = 0
    private var baseline: CGFloat?
    private var pressed: Int?
    private var menu: MenuFrames?
    private var entered = false

    var deadline: Int? {
        guard id != nil, menu == nil else { return nil }
        let normal = since + Self.dwell
        return min(normal, pressed.map { $0 + Self.pressureDwell } ?? normal)
    }

    static func pressure(force: CGFloat, maximum: CGFloat, estimated: Bool, predicted: Bool) -> CGFloat? {
        guard force.isFinite, maximum.isFinite, maximum > 0, !estimated, !predicted else { return nil }
        return min(1, max(0, force / maximum))
    }

    mutating func reduce(_ event: ChoiceEvent) -> ChoiceEffect {
        switch event {
        case let .begin(token, tip, time, force):
            self = Self()
            id = token
            lastTime = time
            origin = tip
            since = time
            baseline = force
            return .none
        case let .move(token, point, time, force):
            guard token == id, time >= lastTime else { return .none }
            lastTime = time
            let dx = point.x - origin.x, dy = point.y - origin.y
            let moved = hypot(dx, dy) > Self.radius
            if let menu {
                let target = menu.choice(at: point)
                if target != nil { entered = true }
                let towardMenu = (menu.frame.midY - origin.y) * dy > 0 && abs(dy) > abs(dx) * 0.28
                if entered || !moved || towardMenu {
                    return .preview(target)
                }
                self.menu = nil
            }
            if baseline == nil { baseline = force }
            if moved {
                origin = point
                since = time
                pressed = nil
                return .drag
            }
            if let force, let baseline, force >= baseline + Self.increase {
                pressed = pressed ?? time
            } else { pressed = nil }
            return .none
        case let .tick(token, time, frames):
            guard token == id, time >= lastTime, let deadline, time >= deadline, let frames,
                  !frames.frame.contains(origin) else { return .none }
            lastTime = time
            menu = frames
            return .show
        case let .end(token, point):
            guard token == id else { return .none }
            defer { self = Self() }
            if let target = menu?.choice(at: point) { return .commit(target) }
            // 进入按钮后又滑出是撤回选择；普通抬笔默认标记。
            return entered ? .keep : .finishSelection
        case .cancel:
            self = Self()
            return .cancel
        }
    }
}
