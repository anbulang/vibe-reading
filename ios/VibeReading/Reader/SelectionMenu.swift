import UIKit

@MainActor
final class SelectionMenu: UIView {
    var perform: ((CardAction) -> Void)?
    private var markColor = HighlightColor.yellow
    private let mark = UIButton(type: .system)
    private let explain = UIButton(type: .system)
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 14
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowOffset = .init(width: 0, height: 3)
        layer.shadowRadius = 11
        for button in [mark, explain] {
            let marking = button === mark
            var config = UIButton.Configuration.plain()
            config.title = marking ? "标记" : "解释"
            config.image = UIImage(systemName: marking ? "highlighter" : "sparkles")
            config.imagePadding = 6
            config.contentInsets = .init(top: 0, leading: 0, bottom: 0, trailing: 0)
            config.cornerStyle = .medium
            button.configuration = config
            button.accessibilityIdentifier = marking ? "selection.mark" : "selection.explain"
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                perform?(marking ? .mark(markColor) : .explain)
            }, for: .touchUpInside)
            addSubview(button)
        }
        isHidden = true
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        mark.frame = CGRect(x: 0, y: 0, width: bounds.midX, height: bounds.height)
        explain.frame = mark.frame.offsetBy(dx: bounds.midX, dy: 0)
    }

    func display(_ frames: MenuFrames, color: HighlightColor, changeColor: Bool, sliding: Bool) {
        frame = frames.frame
        markColor = color
        mark.menu = changeColor && !sliding ? UIMenu(children: HighlightColor.allCases.map { option in
            let image = UIImage(systemName: "circle.fill")?.withTintColor(option.color, renderingMode: .alwaysOriginal)
            return UIAction(title: option.label, image: image, state: color == option ? .on : .off) { [weak self] _ in
                self?.perform?(.mark(option))
            }
        }) : nil
        mark.showsMenuAsPrimaryAction = mark.menu != nil
        mark.configuration?.title = mark.menu == nil ? "标记" : "换色"
        isUserInteractionEnabled = !sliding
        preview(nil)
        isHidden = false
    }

    func preview(_ choice: Choice?) {
        for button in [mark, explain] {
            let selected = choice == (button === mark ? Choice.mark : .explain)
            button.configuration?.baseForegroundColor = selected ? .white : .label
            button.configuration?.background.backgroundColor = selected ? .systemBlue : .clear
        }
    }
}

@MainActor
final class SelectionHandle: UIView {
    let isStart: Bool
    let bar = UIView()
    let dot = UIView()
    var onPan: ((UIPanGestureRecognizer) -> Void)?

    init(isStart: Bool) {
        self.isStart = isStart
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        bar.backgroundColor = .systemBlue
        dot.backgroundColor = .systemBlue
        dot.layer.cornerRadius = 5
        addSubview(bar)
        addSubview(dot)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan)))
        isHidden = true
    }
    required init?(coder: NSCoder) { nil }
    @objc private func pan(_ gesture: UIPanGestureRecognizer) { onPan?(gesture) }
    func place(at rect: CGRect) {
        center = CGPoint(x: isStart ? rect.minX : rect.maxX, y: isStart ? rect.minY : rect.maxY)
        bar.frame = CGRect(x: 21, y: isStart ? 22 : 22 - rect.height, width: 2, height: rect.height)
        dot.frame = CGRect(x: 17, y: isStart ? 13 : 21, width: 10, height: 10)
        isHidden = false
    }
}
