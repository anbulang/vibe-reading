import PDFKit
import PencilKit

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
    private var loading = true
    private var changedAfterBegin = false
    private(set) var usingTool = false
    private(set) var awaitingInk = false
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
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.bounces = false
        canvas.drawingPolicy = .pencilOnly
        canvas.isDrawingEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.layer.anchorPoint = .zero
        canvas.delegate = self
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
            highlights.show(session.record.cards.items, on: key, geometry: displayGeometry, activeID: session.activeCardID)
        }
        let state = session.tools
        let canDraw = state.mode == .write && !loading && !session.readOnly && displayGeometry != nil && key.bookID == session.book?.id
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
        if recognizer.state == .cancelled || recognizer.state == .failed {
            awaitingInk = false
            endUse()
            return
        }
        if recognizer.state == .changed, !bounds.contains(recognizer.location(in: self)), !outOfBounds {
            outOfBounds = true
            provider?.session.notice("换页请重新落笔")
        }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        usingTool = true
        awaitingInk = true
        changedAfterBegin = false
        outOfBounds = false
        provider?.session.tools.activity = .drawing
        provider?.session.lastDrawn = key
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        if changedAfterBegin { awaitingInk = false }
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
        changedAfterBegin = true
        if !usingTool { awaitingInk = false }
        capture()
        provider?.finishIfDetached(self)
    }

    func capture() {
        guard !loading, let geometry, let session = provider?.session else { return }
        let drawing = canvas.drawing
        if lastDrawing == nil && drawing.strokes.isEmpty { return }
        guard drawing != lastDrawing else { return }
        revision += 1
        lastDrawing = drawing
        session.ink.enqueue(drawing, geometry: geometry, revision: revision, key: key, token: token)
    }
}
