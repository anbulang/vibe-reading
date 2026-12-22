import UIKit

@MainActor
final class SelectionMenu: UIView {
    var perform: ((CardAction) -> Void)?
    var removeMark: (() -> Void)?
    var deleteCard: ((UUID) -> Void)?
    var changeColor: ((HighlightColor) -> Void)?
    private(set) var state = CardMenuState()
    private var markColor = HighlightColor.yellow
    private let mark = UIButton(type: .system)
    private let explain = UIButton(type: .system)
    private var deleteButton: UIButton?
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
            if marking {
                config.imagePlacement = .trailing
            }
            config.titleLineBreakMode = .byCharWrapping
            config.imagePadding = 7
            config.contentInsets = .init(top: 0, leading: 0, bottom: 0, trailing: 0)
            config.cornerStyle = .medium
            button.configuration = config
            button.accessibilityIdentifier = marking ? "selection.mark" : "selection.explain"
            button.accessibilityLabel = config.title
            button.addAction(UIAction { [weak self] _ in
                guard let self, !marking || mark.menu == nil else { return }
                perform?(marking ? .mark(markColor) : .explain)
            }, for: .touchUpInside)
            addSubview(button)
        }
        isHidden = true
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width / (deleteButton == nil ? 2 : 3)
        mark.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        explain.frame = mark.frame.offsetBy(dx: width, dy: 0)
        deleteButton?.frame = mark.frame.offsetBy(dx: width * 2, dy: 0)
    }

    func display(_ frames: MenuFrames, state: CardMenuState, fallback: HighlightColor,
                 sliding: Bool, deleteID: UUID? = nil) {
        self.state = state
        frame = frames.frame
        let marked = state.highlight != nil
        let color = state.highlight ?? fallback
        markColor = color
        // 长标题留足四个字的宽度，沿用原有滑选和点按区域。
        explain.configuration?.title = state.conversationTitle
        explain.configuration?.image = state.hasConversation ? nil : UIImage(systemName: "sparkles")
        explain.accessibilityLabel = state.conversationTitle
        mark.configuration?.image = UIImage(systemName: "circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium))?
            .withTintColor(color.color, renderingMode: .alwaysOriginal)
        mark.accessibilityValue = color.label
        mark.accessibilityHint = marked ? "更改颜色或" + state.unmarkTitle : "标记选中文字"
        mark.menu = marked && !sliding ? palette(selected: color) : nil
        mark.showsMenuAsPrimaryAction = mark.menu != nil
        configureDelete(marked && !sliding && frames.includesDelete ? deleteID : nil)
        isUserInteractionEnabled = !sliding
        preview(nil)
        isHidden = false
    }

    private func configureDelete(_ id: UUID?) {
        deleteButton?.removeFromSuperview()
        deleteButton = nil
        setNeedsLayout()
        guard let id else { return }
        let button = UIButton(type: .system)
        var config = UIButton.Configuration.plain()
        config.title = state.deleteTitle
        config.titleLineBreakMode = .byCharWrapping
        config.baseForegroundColor = .systemRed
        config.contentInsets = .zero
        button.configuration = config
        button.accessibilityIdentifier = "selection.delete"
        button.accessibilityLabel = state.deleteTitle
        button.accessibilityHint = state.hasDetails ? "同时移除高亮和卡片内容，10 秒内可撤销" : "10 秒内可撤销"
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, let button, deleteButton === button, !isHidden else { return }
            deleteCard?(id)
        }, for: .touchUpInside)
        deleteButton = button
        addSubview(button)
    }

    private func palette(selected: HighlightColor) -> UIMenu {
        let options = HighlightColor.allCases.filter { $0 != .aurora || state.hasExplanation }
        let colors = options.map { option in
            let image = UIImage(systemName: "circle.fill")?.withTintColor(option.color, renderingMode: .alwaysOriginal)
            return UIAction(title: option.label, image: image, state: selected == option ? .on : .off) { [weak self] _ in
                self?.changeColor?(option)
            }
        }
        let remove = UIAction(title: state.unmarkTitle, image: UIImage(systemName: "minus.circle")) { [weak self] _ in
            self?.removeMark?()
        }
        return UIMenu(children: colors + [remove])
    }

    func preview(_ choice: Choice?) {
        for button in [mark, explain] {
            let selected = choice == (button === mark ? Choice.mark : .explain)
            let tint = button === explain && state.hasExplanation ? HighlightColor.aurora.color : UIColor.label
            button.configuration?.baseForegroundColor = selected ? .white : tint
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
    var touchesOtherMark: ((CGPoint) -> Bool)?
    private var textArea = CGRect.zero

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

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // 短词可能完全落在两个拖柄的热区里。保留端点和外围热区，让词内点按到达 PDF。
        guard super.point(inside: point, with: event) else { return false }
        if dot.frame.contains(point) || bar.frame.contains(point) { return true }
        return !textArea.contains(point) && touchesOtherMark?(convert(point, to: superview)) != true
    }

    func place(at rect: CGRect) {
        // 细线与圆点完全放在文字外侧。PDFKit 的辅助点按可能恰好落在首字左上角。
        center = CGPoint(x: isStart ? rect.minX - 1 : rect.maxX + 1, y: isStart ? rect.minY : rect.maxY)
        textArea = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
        bar.frame = CGRect(x: 21, y: isStart ? 22 : 22 - rect.height, width: 2, height: rect.height)
        dot.frame = CGRect(x: 17, y: isStart ? 12 : 22, width: 10, height: 10)
        isHidden = false
    }
}
