import SwiftUI

/// 只有引导视图使用临时展开状态。收起线索或切自由讲解不触碰本章实际脑图。
struct OutputGuideView: View {
    let guide: OutputGuide
    let generation: UUID
    @Binding var view: OutputViewState
    let materials: () -> Void
    let reference: (OutputHint) -> Void
    @State private var input = ChapterMapInteraction()
    @State private var temporary: [ChapterMap.Node: Bool] = [:]
    @State private var scene: ChapterMapScene?
    @State private var hintVisible = false
    @State private var restored = false
    @State private var pendingFocus: ChapterMap.Node?
    @State private var relation: String?

    private struct Request: Equatable {
        let generation: UUID
        let expansion: [ChapterMap.Node: Bool]
    }

    private var request: Request { .init(generation: generation, expansion: temporary) }
    private var selected: UUID? { guide.restored(view.cardID) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("章节脑图").font(.headline).lineLimit(1)
                Spacer()
                Button(action: materials) {
                    Label("查看材料", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .layoutPriority(1)
                .accessibilityIdentifier("output.materials")
            }
            .padding(.leading, 12).padding(.trailing, 16)
            Divider()
            if let scene {
                ChapterMapCanvas(scene: scene, review: guide.review, input: $input, guide: guide,
                                 selected: selected, perform: act)
                    .onChange(of: input.viewport) { _, viewport in
                        guard viewport.size.width > 1, viewport.size.height > 1 else { return }
                        if !restored {
                            restore(scene)
                        } else {
                            view.mapCenter = viewport.outputCenter
                            view.mapScale = viewport.scale
                        }
                    }
            } else { ProgressView("正在展开章节…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text(relation ?? guide.clue(selected)).font(.headline).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    if guide.candidates.count > 1 || selected == nil && guide.first != nil {
                        Button { choose(guide.next(after: selected)) } label: {
                            Text("换个起点").frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("output.next")
                    }
                    Spacer()
                    if let id = selected, let card = guide.map[id] {
                        Button {
                            reference(guide.hint(id))
                            hintVisible = true
                        } label: {
                            Label("看提示", systemImage: "lightbulb")
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("output.hint")
                        .popover(isPresented: $hintVisible) {
                            OutputCardHint(card: card, position: guide.review.position(card))
                                .presentationCompactAdaptation(.sheet)
                        }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.top, 9)
        }
        .background(Color(uiColor: .systemBackground))
        .task(id: request) { [request] in
            let expanding = !restored || pendingFocus != nil
                ? guide.revealing(selected, in: request.expansion) : request.expansion
            let map = guide.map
            let next = await Task.detached(priority: .userInitiated) {
                ChapterMapScene(map: map, temporary: expanding)
            }.value
            guard !Task.isCancelled, request == self.request else { return }
            scene = next
            input.update(bounds: next.layout.bounds, size: input.viewport.size)
            if !restored && input.viewport.size.width > 1 { restore(next) }
            if let node = pendingFocus { focus(node, in: next); pendingFocus = nil }
        }
        .onChange(of: generation) {
            if view.cardID != nil && selected == nil { choose(nil) }
        }
    }

    private func restore(_ scene: ChapterMapScene) {
        restored = true
        if let center = view.mapCenter, let scale = view.mapScale {
            input.focus(on: center, scale: scale)
        } else if input.viewport.scale < 0.45 {
            if let selected {
                focus(.card(selected), in: scene)
            } else {
                input.focus(on: .init(x: scene.layout.topic.midX, y: scene.layout.topic.midY), scale: 0.86)
            }
        }
    }

    private func focus(_ node: ChapterMap.Node, in scene: ChapterMapScene) {
        guard let frame = scene.layout.frames[node] else { return }
        input.focus(on: CGPoint(x: frame.midX, y: frame.midY), scale: max(0.82, input.viewport.scale))
    }

    private func choose(_ id: UUID?) {
        relation = nil
        view.cardID = guide.restored(id)
        guard let scene else { return }
        guard let id = selected else {
            input.focus(on: .init(x: scene.layout.topic.midX, y: scene.layout.topic.midY), scale: 0.86)
            return
        }
        let node = ChapterMap.Node.card(id)
        if scene.layout.frames[node] == nil {
            pendingFocus = node
            temporary = guide.revealing(id, in: temporary)
        } else { focus(node, in: scene) }
    }

    private func act(_ intent: ChapterMapIntent) {
        switch intent {
        case .select(.node(.card(let id))):
            if guide.restored(id) != nil { choose(id) }
            else { relation = guide.clue(id) }
        case .toggle(let node, let expanded):
            temporary[node] = expanded
        case .select(.node(let node)):
            if let scene, let expanded = scene.expanded[node] { temporary[node] = !expanded }
            else if let scene { focus(node, in: scene) }
        case .select(.relation(let key)):
            if let link = guide.map.relations.first(where: { $0.id == key }) {
                relation = "\(guide.clue(link.from)) · \(link.kind.reading) · \(guide.clue(link.to))"
            }
        default: break
        }
    }
}

private struct OutputCardHint: View {
    let card: ChapterMap.Card
    let position: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(position).font(.caption).foregroundStyle(.secondary)
                    if let text = card.original.source.text?.quote { entry("原文", text) }
                    if let note = card.original.note { entry("我的备注", note) }
                    ForEach(card.original.attachments) { copy in InkPreview(copy: copy, height: 130) }
                    ForEach(card.dialogue()) { line in
                        entry(line.message.kind == .question ? "我问过" : "AI 解释", line.text)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .navigationTitle("参考提示").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("收起") { dismiss() } }
        }
        .frame(idealWidth: 360, idealHeight: 460)
    }

    private func entry(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(text)
        }
    }
}
