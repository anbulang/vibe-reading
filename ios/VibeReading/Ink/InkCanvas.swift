import PDFKit
import PencilKit
import UIKit.UIGestureRecognizerSubclass

/// 只观察笔尖是否还有待更新的属性。永不识别动作，不拦截 PencilKit 或手指手势。
private final class PencilLiftObserver: UIGestureRecognizer {
    private var estimates = Set<NSNumber>()
    weak var owner: InkCanvas?

    init(owner: InkCanvas) {
        self.owner = owner
        super.init(target: nil, action: nil)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    private func observe(_ touch: UITouch) {
        guard let index = touch.estimationUpdateIndex else { return }
        if touch.estimatedPropertiesExpectingUpdates.isEmpty { estimates.remove(index) }
        else { estimates.insert(index) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        estimates.removeAll()
        touches.forEach(observe)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { (event.coalescedTouches(for: touch) ?? [touch]).forEach(observe) }
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        touches.forEach(observe)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        touches.forEach(observe)
        owner?.pencilLifted(expectingUpdates: !estimates.isEmpty)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        owner?.cancelPencil()
        state = .failed
    }
}

final class PageCanvasView: PKCanvasView {
    private let pageUndo = UndoManager()
    override var undoManager: UndoManager? { pageUndo }
}

/// 画布永远使用原始落笔坐标。版面变化只改视图变换，不改 PKStroke 的采样点。
@MainActor
final class InkCanvas: UIView, PKCanvasViewDelegate {
    let key: PageKey
    let token: UUID
    let canvas = PageCanvasView()
    private let highlights = HighlightLayer()
    private(set) lazy var lasso = LassoOverlay(owner: self)
    weak var provider: PageOverlayProvider?
    weak var page: PDFPage?
    private(set) var geometry: PageGeometry?
    private(set) var displayGeometry: PageGeometry?
    private var lastDrawing: PKDrawing?
    private var revision: UInt64 = 0
    private var lastNotifiedRevision: UInt64 = 0
    private var loading = true
    private var changedAfterBegin = false
    private(set) var usingTool = false
    private var confirmedLift = false
    // PencilKit 按整页交付快照。连续落笔时，前几笔可以逐笔到达，也可以被一次通知合并。
    private struct PendingInk {
        enum Expectation { case none, stroke, notification }
        var current = Expectation.none
        private var earlierPending = false
        private var earlierMissing = 0
        var any: Bool { earlierPending || current != .none }
        var needsStrokes: Bool { earlierMissing > 0 || current == .stroke }

        mutating func begin(eraser: Bool) {
            earlierPending = any
            if current == .stroke { earlierMissing += 1 }
            current = eraser ? .notification : .stroke
        }

        mutating func capture(added: Int) {
            guard added > 0 else { return }
            if added > earlierMissing && current == .stroke { current = .notification }
            earlierMissing = max(0, earlierMissing - added)
        }

        mutating func confirmDrawing() -> Bool {
            guard earlierMissing == 0 else { return false }
            earlierPending = false
            return current == .notification
        }
    }
    var awaitingInk: Bool { pendingInk.any }
    private var pendingInk = PendingInk() {
        didSet {
            if oldValue.any != pendingInk.any {
                provider?.session.ink.notePencil(key, token: token, awaiting: pendingInk.any)
            }
        }
    }
    private var outOfBounds = false
    private var inkTool: ReaderTool?
    private var inkColor: InkColor?

    init(key: PageKey, page: PDFPage, provider: PageOverlayProvider) {
        self.key = key
        self.page = page
        self.provider = provider
        token = provider.session.ink.attach(key)
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = true
        // PDF 纸面不随界面变暗。只固定墨迹层，避免 PencilKit 把黑笔换成白笔。
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.bounces = false
        canvas.drawingPolicy = .pencilOnly
        canvas.isDrawingEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.layer.anchorPoint = .zero
        canvas.delegate = self
        canvas.addGestureRecognizer(PencilLiftObserver(owner: self))
        canvas.drawingGestureRecognizer.addTarget(self, action: #selector(drawingMoved))
        addSubview(highlights)
        addSubview(canvas)
        addSubview(lasso)
        let ink = provider.session.ink
        Task { [weak self,token] in
            do {
                let saved = try await ink.restore(key,token:token)
                guard let self else { return }
                if let saved { try restore(saved) }
                loading = false
                setNeedsLayout()
                updateTool()
            } catch is CancellationError { }
            catch { self?.provider?.session.notice("本页笔迹损坏，已保留原始记录。") }
        }
        updateTool()
    }

    required init?(coder: NSCoder) { nil }

    private func restore(_ saved: InkPage) throws {
        guard saved.geometry.valid else { throw LibraryError.damaged }
        let drawing = try PKDrawing(data: saved.drawingData)
        geometry = saved.geometry
        revision = saved.revision
        canvas.drawing = drawing
        lastDrawing = canvas.drawing
        canvas.undoManager?.removeAllActions()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let page, let pdf = provider?.pdf, !bounds.isEmpty, superview != nil, !usingTool else { return }
        do {
            let display = try PageGeometry.measuring(size: bounds.size, crop: page.bounds(for: .cropBox),
                                                      rotation: page.rotation) { [self] point in
                pdf.convert(convert(point, to: pdf), to: page)
            }
            displayGeometry = display
            if geometry == nil { geometry = display }
            guard let original = geometry else { return }
            let projected = try original.map(to: display)
            let originalBounds = original.crop.applying(original.canvasToPage.inverted()).standardized
            let size = originalBounds.size
            if canvas.bounds.size != size {
                canvas.bounds = CGRect(origin: .zero, size: size)
                canvas.contentSize = size
            }
            canvas.layer.position = .zero
            canvas.transform = projected
        } catch {
            displayGeometry = nil
            provider?.session.notice("本页暂时无法定位笔迹，请重新打开。")
        }
        updateTool()
    }

    func updateTool() {
        guard let session = provider?.session, !usingTool else { return }
        if let displayGeometry {
            highlights.frame = bounds
            highlights.show(session.record.cards.items, on: key, geometry: displayGeometry,
                            activeID: session.activeCardID, page: page, focusedID: session.focusedCardID)
        }
        let state = session.tools
        let canDraw = state.mode == .write && !loading && !session.busy && !session.readOnly && displayGeometry != nil && key.bookID == session.book?.id
        isUserInteractionEnabled = canDraw
        canvas.isDrawingEnabled = canDraw && state.current != .lasso
        lasso.frame = bounds
        lasso.setVisible(canDraw && state.current == .lasso)
        guard state.mode == .write, state.current != .lasso,
              inkTool != state.current || inkColor != state.color else { return }
        inkTool = state.current
        inkColor = state.color
        if state.current == .eraser {
            canvas.tool = PKEraserTool(.vector)
        } else {
            canvas.tool = PKInkingTool(state.current == .pen ? .pen : .pencil, color: state.color.uiColor)
        }
    }

    @objc private func drawingMoved() {
        let recognizer = canvas.drawingGestureRecognizer
        trackDrawing(recognizer.state, at: recognizer.location(in: self))
    }

    func trackDrawing(_ state: UIGestureRecognizer.State, at point: CGPoint) {
        if state == .cancelled || (state == .failed && usingTool) {
            cancelPencil()
            return
        }
        if state == .changed || state == .ended, !bounds.contains(point), !outOfBounds {
            outOfBounds = true
            provider?.session.notice("换页请重新落笔")
        }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        usingTool = true
        if !awaitingInk { lastNotifiedRevision = revision }
        pendingInk.begin(eraser: canvasView.tool is PKEraserTool)
        changedAfterBegin = false
        confirmedLift = false
        outOfBounds = false
        provider?.session.tools.activity = .drawing
    }

    func pencilLifted(expectingUpdates: Bool) {
        confirmedLift = !expectingUpdates
        if !usingTool && confirmedLift && changedAfterBegin {
            capture()
            pendingInk.current = .none
            provider?.finishIfDetached(self)
        }
    }

    func cancelPencil() {
        guard usingTool || awaitingInk else { return }
        capture()
        pendingInk.current = .none
        if usingTool { endUse() }
        else { provider?.finishIfDetached(self) }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        capture()
        // 空擦和取消只能结束本次操作，不能确认更早的笔迹。
        if canvasView.tool is PKEraserTool || (changedAfterBegin && confirmedLift) { pendingInk.current = .none }
        endUse()
    }

    private func endUse() {
        guard usingTool else { return }
        usingTool = false
        if provider?.session.tools.activity == .drawing { provider?.session.tools.activity = .idle }
        setNeedsLayout()
        updateTool()
        provider?.finishIfDetached(self)
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !loading else { return }
        capture()
        // 同一份估计笔压的重复通知不能释放离屏画布。抬笔先采集的新图仍需接受首次通知。
        guard revision != lastNotifiedRevision else { return }
        lastNotifiedRevision = revision
        if pendingInk.confirmDrawing() {
            changedAfterBegin = true
            if !usingTool { pendingInk.current = .none }
        }
        provider?.finishIfDetached(self)
    }

    func capture() {
        guard !loading, let geometry, let session = provider?.session else { return }
        let drawing = canvas.drawing
        if lastDrawing == nil && drawing.strokes.isEmpty { return }
        guard drawing != lastDrawing else { return }
        if pendingInk.needsStrokes {
            pendingInk.capture(added: drawing.strokes.count - (lastDrawing?.strokes.count ?? 0))
        }
        revision += 1
        lastDrawing = drawing
        session.ink.enqueue(drawing, geometry: geometry, revision: revision, key: key, token: token)
    }
}
