import PDFKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
final class WritingTouchGuard: UIGestureRecognizer {
    struct Contact {
        enum Width { case unknown, normal, wide }

        let origin: CGPoint
        let beganAt: TimeInterval
        var width: Width = .unknown

        mutating func observe(radius: CGFloat, tolerance: CGFloat, movingAlone: Bool) {
            // 快滑的第一次移动和指腹变宽可能同时上报。已有普通触点时按起滑前的大小判断。
            if movingAlone && width == .normal { return }
            // 半径扣除容差后的下限。无法测量时，保留上次可靠的判断。
            guard width != .wide, radius.isFinite, tolerance.isFinite,
                  tolerance >= 0, radius > tolerance else { return }
            width = radius - tolerance >= 36 ? .wide : .normal
        }
    }

    enum Decision { case observe, protect, navigate }

    private weak var session: ReaderSession?
    private var contacts: [ObjectIdentifier: Contact] = [:]
    #if DEBUG
    // 仅在隔离样书中替换半径，真实的拖动、捏合和 PDFKit 响应仍由设备处理。
    private let wideFixture = DebugFixture.current != nil && ProcessInfo.processInfo.arguments.contains("-vr-wide-contact")
    private let thumbFixture = DebugFixture.current != nil && ProcessInfo.processInfo.arguments.contains("-vr-wide-thumb")
    private let changingFixture = DebugFixture.current != nil && ProcessInfo.processInfo.arguments.contains("-vr-changing-contact")
    private var thumb: ObjectIdentifier?
    #endif

    init(session: ReaderSession) {
        self.session = session
        super.init(target: nil, action: nil)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        isEnabled = false
    }

    static func decision(_ tools: ToolState, _ contacts: [Contact], moved: Bool) -> Decision {
        guard tools.mode == .write else { return .navigate }
        if tools.activity == .drawing || tools.activity == .lasso { return .protect }
        let wide = contacts.count { $0.width == .wide }
        // 单指已开始正常拖动，交给 PDFKit 完成本次手势。途中指腹压宽不能再抢回滚动。
        if contacts.count == 1, wide == 0, moved { return .navigate }
        // 两指可能先后落下，拇指的接触面也可能很大。等移动意图明确再让 PDFKit 接手。
        if contacts.count == 2, wide == 0 ||
            (wide == 1 && abs(contacts[0].beganAt - contacts[1].beganAt) <= 0.25) {
            return moved ? .navigate : .observe
        }
        guard wide > 0 else { return .observe }
        // 单个宽触点先观察。若一接触就开始保护，后来落下的第二指无法再发起缩放。
        return contacts.count == 1 && !moved ? .observe : .protect
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool {
        // 只与纸面导航竞争，不能抢占 PencilKit、套索或页面外的手势。
        guard let pdf = view as? PDFView, let target = other.view,
              target === pdf || (target.isDescendant(of: pdf) && pdf.documentView?.isDescendant(of: target) == true)
        else { return false }
        return other is UIPanGestureRecognizer || other is UIPinchGestureRecognizer || other is UITapGestureRecognizer
    }

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    private func inspect(_ touches: Set<UITouch>) {
        guard let tools = session?.tools else { return }
        var moved = false
        for touch in touches {
            let id = ObjectIdentifier(touch)
            let point = touch.location(in: view)
            var contact = contacts[id] ?? Contact(origin: point, beganAt: touch.timestamp)
            let travel = hypot(point.x - contact.origin.x, point.y - contact.origin.y)
            let moving = travel >= 4
            var radius = touch.majorRadius
            #if DEBUG
            if wideFixture { radius = 40 + touch.majorRadiusTolerance }
            if thumbFixture {
                if thumb == nil { thumb = id }
                radius = (thumb == id ? 40 : 20) + touch.majorRadiusTolerance
            }
            if changingFixture {
                radius = (travel > 7 ? 40 : 24) + touch.majorRadiusTolerance
            }
            #endif
            contact.observe(radius: radius, tolerance: touch.majorRadiusTolerance,
                            movingAlone: moving && contacts.count == 1 && touches.count == 1)
            contacts[id] = contact
            if moving { moved = true }
        }
        // 已进入保护时仍跟踪新接触，直到整组手指都离开。
        guard state == .possible else { return }
        switch Self.decision(tools, Array(contacts.values), moved: moved) {
        case .observe: break
        case .protect: state = .began
        case .navigate: state = .failed
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        inspect(touches)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        inspect(touches)
    }

    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        let wideTap = contacts.values.contains { $0.width == .wide }
        for touch in touches { contacts.removeValue(forKey: ObjectIdentifier(touch)) }
        guard contacts.isEmpty else { return }
        if state == .possible {
            state = !cancelled && wideTap ? .recognized : .failed
        } else if state == .began || state == .changed {
            state = cancelled ? .cancelled : .ended
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches, cancelled: true)
    }

    override func reset() {
        super.reset()
        contacts.removeAll()
        #if DEBUG
        thumb = nil
        #endif
    }
}
