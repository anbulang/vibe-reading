import PencilKit
import SwiftUI

/// 一次讲解只有一块画布和一个文本框。切换模式只调整几何与焦点。
@MainActor @Observable
final class OutputSurface: NSObject, PKCanvasViewDelegate, UITextViewDelegate, UIPencilInteractionDelegate {
    let canvas = PageCanvasView()
    let text = UITextView()
    var view: OutputViewState {
        didSet {
            guard view != oldValue else { return }
            if oldValue.input != view.input {
                if view.input == .ink { text.resignFirstResponder() }
                else { Task { @MainActor in if view.input == .text { text.becomeFirstResponder() } } }
            }
            if view.color != oldValue.color || view.erasing != oldValue.erasing { updateTool() }
            onView(view)
        }
    }
    private(set) var canUndo = false
    private(set) var canRedo = false
    private var delivery = OutputInkDelivery()
    var writing: Bool { !delivery.ready }
    private(set) var offset: CGFloat = 0
    @ObservationIgnored var onView: (OutputViewState) -> Void = { _ in }
    @ObservationIgnored var onDraw: (PKDrawing) -> Void = { _ in }
    @ObservationIgnored var onType: (String) -> Void = { _ in }
    @ObservationIgnored private var size = CGSize.zero
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var last: PKDrawing

    init(view: OutputViewState, drawing: PKDrawing, typed: String) {
        self.view = view
        self.last = drawing
        super.init()
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .pencilOnly
        canvas.alwaysBounceVertical = true
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.drawing = drawing
        canvas.undoManager?.removeAllActions()
        canvas.delegate = self
        canvas.drawingGestureRecognizer.addTarget(self, action: #selector(trackCancellation))
        canvas.accessibilityIdentifier = "output.paper"
        canvas.addInteraction(UIPencilInteraction(delegate: self))
        text.backgroundColor = .clear
        text.font = .preferredFont(forTextStyle: .body)
        text.textContainerInset = .init(top: 22, left: 18, bottom: 70, right: 18)
        text.adjustsFontForContentSizeCategory = true
        text.text = typed
        text.accessibilityLabel = "我的讲解"
        text.accessibilityIdentifier = "output.text"
        text.delegate = self
        updateTool()
    }

    private func updateTool() {
        if view.erasing { canvas.tool = PKEraserTool(.vector) }
        else { canvas.tool = PKInkingTool(.pen, color: view.color.uiColor, width: 3.8) }
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard !writing, view.input == .ink else { return }
        switch UIPencilInteraction.preferredTapAction {
        case .switchEraser, .switchPrevious: view.erasing.toggle()
        default: break
        }
    }

    // 固定 760 点的纸面宽度。改变分栏和横竖屏只改变缩放，保留原始压力与时间。
    func resize(_ newSize: CGSize) {
        guard newSize.width > 1, newSize.height > 1, size != newSize else { return }
        applying = true
        defer { applying = false }
        let previousY = view.paperY
        let textY = view.textY
        size = newSize
        let scale = OutputLayout.paperScale(width: size.width)
        canvas.minimumZoomScale = min(scale, canvas.minimumZoomScale)
        canvas.maximumZoomScale = max(scale, canvas.maximumZoomScale)
        canvas.zoomScale = scale
        canvas.minimumZoomScale = scale
        canvas.maximumZoomScale = scale
        extend(to: previousY * scale)
        let y = max(0, min(previousY * scale, canvas.contentSize.height - size.height))
        canvas.setContentOffset(.init(x: 0, y: y), animated: false)
        offset = y
        text.layoutIfNeeded()
        text.contentOffset.y = max(0, min(textY, text.contentSize.height - size.height))
    }

    private func extend(to y: CGFloat) {
        guard size.width > 0 else { return }
        let scale = OutputLayout.paperScale(width: size.width)
        let bottom = last.bounds.isEmpty ? 0 : last.bounds.maxY * scale
        let height = max(1400 * scale, bottom + size.height, y + 2 * size.height)
        if abs(canvas.contentSize.width - size.width) > 0.5 || canvas.contentSize.height < height - 1 {
            canvas.contentSize = .init(width: size.width, height: height)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !applying, size.width > 1, scrollView.window != nil else { return }
        let y = max(0, scrollView.contentOffset.y)
        if scrollView === canvas && view.input == .ink {
            offset = y
            view.paperY = y / OutputLayout.paperScale(width: size.width)
            if y + size.height * 1.25 > canvas.contentSize.height { extend(to: y) }
        } else if scrollView === text && view.input == .text { view.textY = y }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        delivery.begin(eraser: canvasView.tool is PKEraserTool)
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        capture()
        delivery.end()
    }

    @objc private func trackCancellation() {
        let state = canvas.drawingGestureRecognizer.state
        guard state == .cancelled || (state == .failed && delivery.writing) else { return }
        capture()
        delivery.cancel()
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { capture() }

    private func capture() {
        let drawing = canvas.drawing
        if last != drawing {
            delivery.capture(added: drawing.strokes.count - last.strokes.count)
            last = drawing
            onDraw(drawing)
            extend(to: offset)
        }
        updateHistory()
    }

    private func updateHistory() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.canUndo = self.canvas.undoManager?.canUndo == true
            self.canRedo = self.canvas.undoManager?.canRedo == true
        }
    }

    func undo() { canvas.undoManager?.undo(); capture() }
    func redo() { canvas.undoManager?.redo(); capture() }

    func textViewDidChange(_ textView: UITextView) { onType(textView.text) }

    /// 等待抬笔后的 PencilKit 异步交付，再取一次真实画布，不能只依赖上一次 delegate 通知。
    func settle() async -> Bool {
        text.resignFirstResponder()
        capture()
        for _ in 0..<20 {
            if delivery.ready { break }
            try? await Task.sleep(for: .milliseconds(16))
            capture()
        }
        onType(text.text)
        return delivery.ready
    }
}

struct OutputBoardView: View {
    @Bindable var surface: OutputSurface
    let prompt: String?
    let showClues: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if let showClues {
                    tool("脑图", "point.3.connected.trianglepath.dotted", id: "output.clues", action: showClues)
                }
                Picker("表达方式", selection: $surface.view.input) {
                    Text("手写").tag(OutputViewState.Input.ink)
                    Text("键入").tag(OutputViewState.Input.text)
                }
                .pickerStyle(.segmented).frame(maxWidth: 134).accessibilityIdentifier("output.input")
                Spacer(minLength: 2)
                if surface.view.input == .ink {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 1) {
                            tool("笔", "pencil.tip", id: "output.pen", active: !surface.view.erasing) {
                                surface.view.erasing = false
                            }
                            ForEach(InkColor.allCases, id: \.self) { color in colorButton(color) }
                            eraser
                            history
                        }.fixedSize()
                        HStack(spacing: 1) {
                            palette
                            eraser
                            history
                        }.fixedSize()
                        Menu { paletteOptions; eraser; history } label: {
                            Image(systemName: "pencil.tip.crop.circle").frame(width: 44, height: 44)
                        }.accessibilityLabel("书写工具")
                    }
                } else {
                    tool("收起键盘", "keyboard.chevron.compact.down", id: "output.keyboard") {
                        surface.text.resignFirstResponder()
                    }
                }
            }
            .padding(.horizontal, 9).frame(minHeight: 50)
            .background(.bar).disabled(surface.writing)
            Divider()
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    let handwriting = surface.view.input == .ink
                    OutputPaperLines(offset: surface.offset)
                        .opacity(handwriting ? 1 : 0)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    OutputCanvas(canvas: surface.canvas)
                        .opacity(handwriting ? 1 : 0)
                        .allowsHitTesting(handwriting)
                        .accessibilityHidden(!handwriting)
                    OutputTyping(text: surface.text)
                        .opacity(handwriting ? 0 : 1)
                        .allowsHitTesting(!handwriting)
                        .accessibilityHidden(handwriting)
                    if let prompt, !surface.writing {
                        Text(prompt)
                            .font(.body).foregroundStyle(handwriting ? Color(white: 0.47) : .secondary)
                            .padding(.top, handwriting ? 32 : 60).padding(.horizontal, 24)
                            .allowsHitTesting(false).accessibilityIdentifier("output.opening")
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .background(surface.view.input == .ink ? Color.white : Color(uiColor: .systemBackground))
                .onChange(of: proxy.size, initial: true) { surface.resize(proxy.size) }
                .clipped()
            }
        }
    }

    private var eraser: some View {
        tool("橡皮", "eraser", id: "output.eraser", active: surface.view.erasing) { surface.view.erasing.toggle() }
    }

    @ViewBuilder private var history: some View {
        tool("撤销", "arrow.uturn.backward", id: "output.undo", action: surface.undo).disabled(!surface.canUndo)
        tool("重做", "arrow.uturn.forward", id: "output.redo", action: surface.redo).disabled(!surface.canRedo)
    }

    private func tool(_ title: String, _ icon: String, id: String, active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).labelStyle(.iconOnly)
                .frame(width: 42, height: 44).contentShape(Rectangle())
                .background(active ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 10))
        }
        .accessibilityIdentifier(id).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func choose(_ color: InkColor) {
        surface.view.color = color
        surface.view.erasing = false
    }

    private func swatch(_ color: InkColor) -> some View {
        Circle().fill(Color(uiColor: color.uiColor))
            .overlay(Circle().stroke(.gray.opacity(0.5), lineWidth: 1))
            .frame(width: 19, height: 19)
            .padding(4)
            .overlay(Circle().stroke(surface.view.color == color && !surface.view.erasing
                                      ? Color.accentColor : .clear, lineWidth: 2))
            .frame(width: 39, height: 44).contentShape(Rectangle())
    }

    private func colorButton(_ color: InkColor) -> some View {
        Button { choose(color) } label: { swatch(color) }
            .accessibilityLabel(color.label).accessibilityIdentifier("output.color.\(color.rawValue)")
            .accessibilityAddTraits(surface.view.color == color && !surface.view.erasing ? .isSelected : [])
    }

    private var palette: some View {
        Menu { paletteOptions } label: { swatch(surface.view.color) }.accessibilityLabel("笔的颜色")
    }

    private var paletteOptions: some View {
        ForEach(InkColor.allCases, id: \.self) { color in
            Button { choose(color) } label: {
                Label(color.label, systemImage: "circle.fill").foregroundStyle(Color(uiColor: color.uiColor))
            }
        }
    }
}

private struct OutputPaperLines: View {
    let offset: CGFloat

    var body: some View {
        Canvas { context, size in
            let interval = 46 * OutputLayout.paperScale(width: size.width)
            var path = Path()
            for y in stride(from: interval - offset.truncatingRemainder(dividingBy: interval),
                            through: size.height, by: interval) {
                path.move(to: .init(x: 18, y: y))
                path.addLine(to: .init(x: size.width - 18, y: y))
            }
            context.stroke(path, with: .color(.blue.opacity(0.12)), lineWidth: 0.7)
        }
    }
}

private struct OutputCanvas: UIViewRepresentable {
    let canvas: PKCanvasView
    func makeUIView(context: Context) -> PKCanvasView { canvas }
    func updateUIView(_ uiView: PKCanvasView, context: Context) {}
}

private struct OutputTyping: UIViewRepresentable {
    let text: UITextView
    func makeUIView(context: Context) -> UITextView { text }
    func updateUIView(_ uiView: UITextView, context: Context) {}
}
