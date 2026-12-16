import SwiftUI

extension InkColor {
    var uiColor: UIColor {
        switch self {
        case .black: .black
        case .blue: .systemBlue
        case .red: .systemRed
        case .green: .systemGreen
        }
    }

    var label: String {
        switch self {
        case .black: "黑色"
        case .red: "红色"
        case .blue: "蓝色"
        case .green: "绿色"
        }
    }
}

struct InkPalette: View {
    static let gripSymbol = "circle.grid.3x3.fill"
    @Bindable var session: ReaderSession
    @State private var resting = CGSize.zero
    @GestureState private var dragging = CGSize.zero
    @State private var barSize = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            ViewThatFits {
                row(compact: false)
                row(compact: true)
            }
            .padding(.horizontal, 7)
            .frame(height: 52)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.secondary.opacity(0.16)))
            .shadow(color: .black.opacity(0.09), radius: 8, y: 3)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { barSize = $0 }
            .position(center(in: proxy.size))
            .padding(.top, 10)
        }
    }

    private func center(in size: CGSize) -> CGPoint {
        let x = size.width / 2 + resting.width + dragging.width
        let y = barSize.height / 2 + resting.height + dragging.height
        return CGPoint(x: min(max(barSize.width / 2, x),size.width - barSize.width / 2),
                       y: min(max(barSize.height / 2, y),size.height - barSize.height / 2 - 16))
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: 0) {
            Image(systemName: Self.gripSymbol)
                .font(.caption).foregroundStyle(.secondary)
                .frame(width: compact ? 32 : 44,height: 44).contentShape(Rectangle())
                .accessibilityLabel("移动工具栏")
                .gesture(DragGesture(coordinateSpace: .global)
                    .updating($dragging) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        resting.width += value.translation.width
                        resting.height += value.translation.height
                    })
            button(session.tools.lastInk == .pencil ? "pencil" : "pencil.tip", "画笔", session.tools.isInking) {
                if session.tools.current == .lasso { session.cancelAttachment() }
                if session.tools.isInking { session.tools.panel = .ink }
                else { session.tools.choose(session.tools.lastInk) }
            }
            if compact {
                Button { session.tools.panel = .color } label: {
                    Circle().fill(Color(uiColor: session.tools.color.uiColor)).frame(width: 20,height: 20)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("选择颜色")
            } else { InkSwatches(session: session) }
            button("lasso", "套索", session.tools.current == .lasso) { session.beginLasso() }
                .accessibilityIdentifier("ink.lasso")
            button("eraser", "橡皮", session.tools.current == .eraser) {
                if session.tools.current == .lasso { session.cancelAttachment() }
                session.tools.choose(.eraser)
            }
            Divider().frame(height: 22).padding(.horizontal, 4)
            button("arrow.uturn.backward", "撤销") { session.controller?.overlays.undo(redo: false) }
            button("arrow.uturn.forward", "重做") { session.controller?.overlays.undo(redo: true) }
        }
        .buttonStyle(.plain)
        .disabled(session.tools.activity != .idle)
        .fixedSize()
    }

    private func button(_ symbol: String, _ name: String, _ active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 44, height: 44)
                .background(active ? Color.accentColor.opacity(0.1) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct InkSwatches: View {
    let session: ReaderSession
    var body: some View {
        ForEach(InkColor.allCases, id: \.self) { color in
            let tint = Color(uiColor: color.uiColor)
            let selected = color == session.tools.color
            Button {
                if session.tools.current == .lasso { session.cancelAttachment() }
                session.tools.color = color
                session.tools.choose(session.tools.lastInk)
                session.tools.panel = nil
            } label: {
                Circle().fill(tint).frame(width: 20, height: 20)
                    .overlay(Circle().stroke(.white.opacity(0.6)))
                    .padding(4).overlay(Circle().stroke(selected ? Color.accentColor : .clear, lineWidth: 1.6))
                    .frame(width: 44,height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(color.label).accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

struct ToolPanel: View {
    let session: ReaderSession
    let panel: PencilPanel

    var body: some View {
        HStack {
            if panel == .color {
                InkSwatches(session: session)
            } else {
                if panel == .tools { item(.select,"选文","selection.pin.in.out") }
                item(.pencil,"铅笔","pencil")
                item(.pen,"钢笔","pencil.tip")
                if panel == .tools { item(.eraser,"橡皮","eraser") }
            }
        }
        .padding(12)
        .presentationCompactAdaptation(.popover)
    }

    private func item(_ tool: ReaderTool, _ name: String, _ icon: String) -> some View {
        Button {
            session.tools.choose(tool)
            session.tools.panel = nil
        } label: {
            VStack(spacing: 6) { Image(systemName: icon); Text(name).font(.caption) }
                .frame(minWidth: 52,minHeight: 48)
                .foregroundStyle(session.tools.current == tool ? Color.accentColor : Color.primary)
        }
    }
}
