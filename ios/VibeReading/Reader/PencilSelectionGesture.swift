import UIKit.UIGestureRecognizerSubclass

/// 只跟踪这一支笔，不吸收手指滚动。UITouch 的预测值和抬笔后的更新都不进入回调。
@MainActor
final class PencilSelectionGesture: UIGestureRecognizer {
    enum Sample {
        case began(UUID, CGPoint, Int, CGFloat?)
        case moved(UUID, CGPoint, Int, CGFloat?)
        case ended(UUID, CGPoint, time: Int? = nil)
        case cancelled
    }
    var onSample: ((Sample) -> Void)?
    private var pencil: UITouch?
    private var token = UUID()

    init() {
        super.init(target: nil, action: nil)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        requiresExclusiveTouchType = true
    }

    private func pressure(_ touch: UITouch) -> CGFloat? {
        PencilChoiceState.pressure(force: touch.force, maximum: touch.maximumPossibleForce,
            estimated: touch.estimatedProperties.contains(.force) || touch.estimatedPropertiesExpectingUpdates.contains(.force),
            predicted: false)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard pencil == nil, let touch = touches.first(where: { $0.type == .pencil }) else { return }
        pencil = touch
        token = UUID()
        state = .began
        if state == .began {
            onSample?(.began(token, touch.preciseLocation(in: view), Int(touch.timestamp * 1000), pressure(touch)))
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = pencil, touches.contains(touch) else { return }
        state = .changed
        onSample?(.moved(token, touch.preciseLocation(in: view), Int(touch.timestamp * 1000), pressure(touch)))
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = pencil, touches.contains(touch) else { return }
        pencil = nil
        onSample?(.ended(token, touch.preciseLocation(in: view), time: Int(touch.timestamp * 1000)))
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        pencil = nil
        onSample?(.cancelled)
        state = .cancelled
    }
    override func reset() {
        if pencil != nil { onSample?(.cancelled) }
        pencil = nil
        super.reset()
    }
}
