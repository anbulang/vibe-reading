import UIKit

extension HighlightColor {
    var color: UIColor {
        switch self {
        case .yellow: .systemYellow
        case .pink: .systemPink
        case .blue: .systemBlue
        case .green: .systemGreen
        }
    }
    var label: String {
        switch self {
        case .yellow: "黄色"
        case .pink: "粉色"
        case .blue: "蓝色"
        case .green: "绿色"
        }
    }
}

@MainActor
final class HighlightLayer: UIView {
    struct Mark: Equatable {
        let rect: CGRect
        let color: HighlightColor
    }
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

    func show(_ cards: [ReadingCard], on key: PageKey, geometry: PageGeometry, activeID: UUID?) {
        let projection = geometry.canvasToPage.inverted()
        marks = cards.compactMap { card -> [Mark]? in
            guard let anchor = card.source.text, anchor.page == key,
                  let color = card.highlight ?? (card.id == activeID ? .blue : nil) else { return nil }
            return anchor.rects.map { Mark(rect: $0.applying(projection), color: color) }
        }.flatMap { $0 }
    }

    override func draw(_ rect: CGRect) {
        for mark in marks where mark.rect.intersects(rect) {
            mark.color.color.withAlphaComponent(mark.color == .yellow ? 0.42 : 0.24).setFill()
            UIBezierPath(roundedRect: mark.rect.insetBy(dx: -1, dy: -0.5), cornerRadius: 3).fill()
        }
    }
}
