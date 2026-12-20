import Foundation

enum Choice: Equatable { case mark, explain }

struct MenuFrames {
    let frame: CGRect
    var includesDelete = false

    func choice(at point: CGPoint) -> Choice? {
        guard frame.contains(point) else { return nil }
        let width = frame.width / (includesDelete ? 3 : 2)
        // 删除只能由独立点按触发，滑动时不能映射成其他动作。
        if point.x >= frame.minX + 2 * width { return nil }
        return point.x < frame.minX + width ? .mark : .explain
    }

    static func place(near tip: CGPoint, avoiding text: CGRect, inside visible: CGRect,
                      includesDelete: Bool = false,
                      coversText: (CGRect) -> Bool = { _ in false }) -> Self? {
        let box = visible.insetBy(dx: 8, dy: 8)
        let width: CGFloat = includesDelete ? min(288, max(3 * 44, box.width)) : 210
        let height: CGFloat = 50
        guard box.width >= width, box.height >= height else { return nil }
        let avoid = text.union(CGRect(origin: tip, size: CGSize(width: 1, height: 1))).insetBy(dx: -15, dy: -18)
        var nearest: Self?
        // 先找选段上方的空白，再试下方。整页都是正文时仍靠近笔尖。
        for y in [avoid.minY - height, avoid.maxY] {
            for offset in [width / 2, 28, width - 28] {
                let x = min(box.maxX - width, max(box.minX, tip.x - offset))
                let rect = CGRect(x: x, y: y, width: width, height: height)
                guard box.contains(rect) else { continue }
                let candidate = Self(frame: rect, includesDelete: includesDelete)
                if nearest == nil { nearest = candidate }
                if !coversText(rect) { return candidate }
            }
        }
        return nearest
    }

    static func tapOnly(in visible: CGRect, near tip: CGPoint, includesDelete: Bool = false) -> Self {
        let width = min(includesDelete ? 288 : 210, max(includesDelete ? 132 : 88, visible.width - 12))
        let y = tip.y < visible.midY ? visible.maxY - 58 : visible.minY + 8
        return Self(frame: CGRect(x: visible.midX - width / 2, y: y, width: width, height: 50),
                    includesDelete: includesDelete)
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
    private var leftTip = false

    var deadline: Int? {
        guard id != nil, menu == nil else { return nil }
        let normal = since + Self.dwell
        return min(normal, pressed.map { $0 + Self.pressureDwell } ?? normal)
    }

    static func pressure(force: CGFloat, maximum: CGFloat, estimated: Bool, predicted: Bool) -> CGFloat? {
        guard force.isFinite, maximum.isFinite, maximum > 0, !estimated, !predicted else { return nil }
        return min(1, max(0, force / maximum))
    }

    static func moved(from origin: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - origin.x, point.y - origin.y) > radius
    }

    func isLongPress(at point: CGPoint, time: Int?) -> Bool {
        id != nil && !entered && !leftTip && !Self.moved(from: origin, to: point)
            && (time ?? lastTime) - since >= Self.dwell
    }

    // 最后一次移动可能只在抬笔事件里出现，和途中移动共用滑向菜单的判定。
    func tracksMenu(at point: CGPoint) -> Bool {
        guard let menu else { return false }
        let dx = point.x - origin.x, dy = point.y - origin.y
        let towardMenu = (menu.frame.midY - origin.y) * dy > 0 && abs(dy) > abs(dx) * 0.28
        return entered || !Self.moved(from: origin, to: point) || towardMenu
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
            if Self.moved(from: origin, to: point) { leftTip = true }
            if let menu {
                let target = menu.choice(at: point)
                if target != nil { entered = true }
                if tracksMenu(at: point) { return .preview(target) }
                self.menu = nil
            }
            if baseline == nil { baseline = force }
            if Self.moved(from: origin, to: point) {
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
