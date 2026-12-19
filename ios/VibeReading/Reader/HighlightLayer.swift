import PDFKit

extension HighlightColor {
    var color: UIColor {
        switch self {
        case .yellow: .systemYellow
        case .pink: .systemPink
        case .blue: .systemBlue
        case .green: .systemGreen
        case .aurora:
            UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(red: 0.73, green: 0.64, blue: 1, alpha: 1)
                    : UIColor(red: 118/255, green: 82/255, blue: 232/255, alpha: 1)
            }
        }
    }
    var label: String {
        switch self {
        case .yellow: "黄色"
        case .pink: "粉色"
        case .blue: "蓝色"
        case .green: "绿色"
        case .aurora: "极光紫"
        }
    }
}

@MainActor
final class HighlightLayer: UIView {
    struct Mark: Equatable {
        let rect: CGRect
        let color: HighlightColor
        var sparkle = false
        var focused = false
    }
    private weak var page: PDFPage?
    private var canvasToPage = CGAffineTransform.identity
    private let star = UIImage(systemName: "sparkles")?.withTintColor(HighlightColor.aurora.color, renderingMode: .alwaysOriginal)
    var marks: [Mark] = [] {
        didSet { if marks != oldValue { setNeedsDisplay() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isOpaque = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { nil }

    func show(_ cards: [ReadingCard], on key: PageKey, geometry: PageGeometry, activeID: UUID?,
              page: PDFPage?, focusedID: UUID? = nil) {
        self.page = page
        canvasToPage = geometry.canvasToPage
        let projection = canvasToPage.inverted()
        marks = cards.compactMap { card -> [Mark]? in
            guard let anchor = card.source.text, anchor.page == key, card.highlightPreference != .removed,
                  let color = card.displayHighlight ?? (card.id == activeID ? .blue : nil) else { return nil }
            let explained = card.hasExplanation
            return anchor.rects.enumerated().map { index, rect in
                Mark(rect: rect.applying(projection), color: color, sparkle: explained && index == 0,
                     focused: card.id == focusedID)
            }
        }.flatMap { $0 }
    }

    override func draw(_ rect: CGRect) {
        for mark in marks where mark.rect.intersects(rect) {
            let band = mark.rect.insetBy(dx: -1, dy: -0.5)
            let path = UIBezierPath(roundedRect: band, cornerRadius: 3)
            if mark.color == .aurora, let context = UIGraphicsGetCurrentContext() {
                drawAurora(in: band, clippedTo: path, context: context)
            } else {
                mark.color.color.withAlphaComponent(mark.color == .yellow ? 0.42 : 0.24).setFill()
                path.fill()
            }
            if mark.sparkle { drawStar(beside: band) }
        }
        // 最后画轮廓，重叠选段仍能看清目标，原有颜色与星光不变。
        for mark in marks where mark.focused && mark.rect.intersects(rect) {
            let path = UIBezierPath(roundedRect: mark.rect.insetBy(dx: -2, dy: -1), cornerRadius: 4)
            UIColor.systemBlue.withAlphaComponent(0.85).setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
    }

    private func drawAurora(in rect: CGRect, clippedTo path: UIBezierPath, context: CGContext) {
        let colors = [UIColor(red: 0.53, green: 0.32, blue: 1, alpha: 0.27).cgColor,
                      UIColor(red: 0.32, green: 0.45, blue: 1, alpha: 0.19).cgColor]
        guard let wash = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                    locations: nil) else { return }
        context.saveGState()
        path.addClip()
        context.drawLinearGradient(wash, start: CGPoint(x: rect.minX, y: rect.midY),
                                   end: CGPoint(x: rect.maxX, y: rect.midY), options: [])
        HighlightColor.aurora.color.withAlphaComponent(0.68).setFill()
        context.fill(CGRect(x: rect.minX, y: rect.maxY - 1.4, width: rect.width, height: 1.4))
        context.restoreGState()
    }

    private func drawStar(beside line: CGRect) {
        // 优先紧跟引文的左边缘，句中选词则退到页边，始终让出正文。
        let size = min(16, line.height * 0.84)
        for x in [line.minX - size - 5, CGFloat(6)] {
            let box = CGRect(x: x, y: line.midY - size / 2, width: size, height: size)
            guard x >= 0, box.maxX < line.minX,
                  page?.selection(for: box.insetBy(dx: -2, dy: -2).applying(canvasToPage))?.string?.isEmpty != false
            else { continue }
            star?.draw(in: box)
            return
        }
    }
}
