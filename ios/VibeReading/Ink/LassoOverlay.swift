import PencilKit

/// 独立的笔轨迹只画在临时层上，从不进入 PKCanvasView 的撤销栈。
@MainActor
final class LassoOverlay: UIView {
    private weak var owner: InkCanvas?
    private let boundary = CAShapeLayer()
    private let selected = CAShapeLayer()
    private var points: [CGPoint] = []
    private var token: UUID?
    private var drawing: PKDrawing?
    private var originalTransform: CGAffineTransform?

    init(owner: InkCanvas) {
        self.owner = owner
        super.init(frame: owner.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        isHidden = true
        selected.strokeColor = UIColor.systemBlue.withAlphaComponent(0.23).cgColor
        selected.lineWidth = 9
        selected.lineCap = .round
        selected.fillColor = nil
        layer.addSublayer(selected)
        boundary.strokeColor = UIColor.systemBlue.cgColor
        boundary.fillColor = UIColor.systemBlue.withAlphaComponent(0.06).cgColor
        boundary.lineDashPattern = [6, 4]
        boundary.lineWidth = 1.3
        boundary.fillRule = .evenOdd
        layer.addSublayer(boundary)
        let pencil = PencilSelectionGesture()
        pencil.onSample = { [weak self] in self?.sample($0) }
        addGestureRecognizer(pencil)
    }
    required init?(coder: NSCoder) { nil }

    func setVisible(_ visible: Bool) {
        if !visible { clear() }
        isHidden = !visible
    }

    func abandonStroke() {
        guard token != nil else { return }
        clear()
        owner?.provider?.session.cancelAttachment()
    }

    private func clear() {
        token = nil
        points = []
        drawing = nil
        originalTransform = nil
        boundary.path = nil
        selected.path = nil
    }

    private func add(_ point: CGPoint) {
        if let last = points.last, hypot(last.x - point.x, last.y - point.y) < 1 { return }
        points.append(point)
        let path = CGMutablePath()
        path.addLines(between: points)
        boundary.path = path
    }

    func sample(_ sample: PencilSelectionGesture.Sample) {
        guard !isHidden, let owner, let session = owner.provider?.session, session.tools.current == .lasso,
              let geometry = owner.geometry, session.attachmentPreview == nil else { return }
        switch sample {
        case let .began(id, point, _, _):
            guard session.tools.activity == .idle, bounds.contains(point) else { return }
            clear()
            session.tools.activity = .lasso
            token = id
            drawing = owner.canvas.drawing
            originalTransform = owner.canvas.transform
            add(point)
        case let .moved(id, point, _, _):
            guard token == id else { return }
            add(point)
        case let .ended(id, point, _):
            guard token == id, let drawing else { return }
            guard originalTransform == owner.canvas.transform else { abandonStroke(); return }
            add(point)
            token = nil
            let loop = points.map { owner.canvas.convert($0, from: self) }
            let outline = CGMutablePath()
            outline.addLines(between: points)
            outline.closeSubpath()
            boundary.path = outline
            if let pdf = owner.provider?.pdf {
                session.attachmentAnchor = convert(outline.boundingBoxOfPath, to: pdf).intersection(pdf.bounds)
            }
            session.finishLoop(drawing: drawing, polygon: loop, page: owner.key, geometry: geometry)
            if let copy = session.attachmentPreview {
                highlight(copy, in: owner)
                self.drawing = nil
            } else { clear() }
        case .cancelled: abandonStroke()
        }
    }

    private func highlight(_ copy: InkAttachment, in owner: InkCanvas) {
        guard let drawing = try? PKDrawing(data: copy.drawingData) else { return }
        let path = CGMutablePath()
        for stroke in drawing.strokes {
            let line = stroke.path.map { owner.canvas.convert($0.location.applying(stroke.transform), to: self) }
            if line.count == 1, let dot = line.first {
                path.move(to: dot)
                path.addLine(to: dot)
            } else { path.addLines(between: line) }
        }
        selected.path = path
    }
}
