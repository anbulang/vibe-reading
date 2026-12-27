import SwiftUI

/// 输入跟随本次表单，不因底下的脑图刷新而被替换。
struct ChapterMapEditor: View {
    @State var draft: ChapterMapDraft
    let display: OrganizationOutputState
    let active: Bool
    let reload: () -> Void
    let save: (ChapterMapDraft) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var failed = false

    private var map: ChapterMap { draft.review.map }
    private var current: Bool { active && display.canPersist(draft.generation) && display.snapshot?.editable == true }
    private var title: String {
        switch draft.target {
        case .title(.card): "原卡标题"
        case .title(.group): "分组标题"
        case .title(.section): "小节标题"
        case .revision: "修订提炼"
        case .grouping: "调整归组"
        case .connect: "添加我的关系"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if (!current || failed) && !saving {
                    Section {
                        Label(failed ? "保存失败，输入已保留。请重试或重新读取材料。" :
                                "材料已刷新或暂时只读。可复制输入，返回后重新核对。", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                        if !draft.text.isEmpty {
                            Button("复制输入并返回") {
                                UIPasteboard.general.setItems([["public.utf8-plain-text": draft.text]],
                                                            options: [.localOnly: true])
                                dismiss()
                            }
                        }
                        if failed || display.snapshot?.isLastRead == true {
                            Button("重新读取，保留输入", action: reload)
                        }
                    }
                }
                fields.disabled(!current)
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else if current {
                        Button("保存", action: submit)
                            .disabled(draft.change(in: display) == nil)
                            .accessibilityIdentifier("map.save")
                    }
                }
            }
        }
        .interactiveDismissDisabled(saving || draft.text != draft.initial)
    }

    private func submit() {
        guard current, !saving, draft.change(in: display) != nil else { return }
        saving = true
        failed = false
        Task {
            do {
                try await save(draft)
                dismiss()
            } catch {
                saving = false
                failed = true
            }
        }
    }

    @ViewBuilder private var fields: some View {
        switch draft.target {
        case .title(let node):
            Section {
                if case .card = node {
                    CardTitleField(title: $draft.text)
                    if draft.hidesCardByClearingTitle {
                        Label("清空后，这张卡可能只在阅读页的原卡列表可见。脑图会隐藏这张卡和相连的关系。",
                              systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(.orange)
                    } else {
                        Text("留空可移除我的标题，原文和备注保留。").font(.footnote)
                    }
                } else {
                    TextField("标题", text: $draft.text, axis: .vertical)
                    if case .section = node {
                        Text("只改本机标题，留空恢复原书小节名。").font(.footnote)
                    }
                }
            }
            if case .card(let id) = node, let card = map[id] {
                Section("原卡") { ChapterMapEndpoint(review: draft.review, card: card, complete: true) }
            }
        case .revision(let id):
            Section("我的修订") {
                TextField("写下你的理解", text: $draft.text, axis: .vertical)
                    .lineLimit(4...16).accessibilityIdentifier("map.revision")
            }
            if let entry = draft.review.summaries.first(where: { $0.id == id }) {
                Section("AI 原建议") {
                    Text(entry.original.title).font(.headline)
                    Text(entry.original.summary)
                    if entry.needsReview { Text("依据待核对").foregroundStyle(.orange) }
                }
            }
        case .grouping(let id):
            if let card = map[id] { grouping(card) }
        case .connect(let id):
            if let card = map[id] { connection(card) }
        }
    }

    @ViewBuilder private func grouping(_ card: ChapterMap.Card) -> some View {
        Section("新建主题并移入") {
            TextField("新主题名称", text: $draft.text)
                .accessibilityIdentifier("map.theme")
                .onChange(of: draft.text) { draft.grouping = .newTheme }
            Text("新主题位于「\(card.groupID.section.source.title)」。归组只改变显示位置，原文不动。").font(.footnote)
            if draft.grouping == .newTheme && !draft.text.isEmpty {
                Label("将移入新主题", systemImage: "checkmark").font(.subheadline)
            } else if !draft.text.isEmpty {
                Button("改用这个新主题") { draft.grouping = .newTheme }
            }
        }
        let original = ChapterMap.GroupID(section: card.section, kind: .section)
        if card.manuallyGrouped || card.groupID != original {
            Section {
                if card.manuallyGrouped {
                    Button { draft.grouping = .automatic } label: {
                        HStack {
                            Text("恢复自动归组")
                            Spacer()
                            if draft.grouping == .automatic { Image(systemName: "checkmark").accessibilityLabel("已选") }
                        }.frame(minHeight: 44)
                    }.accessibilityIdentifier("map.restoreGrouping")
                    Text("取消这张卡的手动归组，按有效的 AI 主题或原书小节重新归组。").font(.footnote)
                }
                if card.groupID != original {
                    choice(original, title: "移回原节 · \(card.section.source.title)", card: card)
                }
            }
        }
        ForEach(draft.review.outline) { branch in
            Section(branch.section.title) {
                let base = branch.section.defaultGroup
                let defaultTitle = branch.groups.first { $0.id == base }?.heading ?? "本节卡片"
                choice(base, title: defaultTitle, card: card)
                ForEach(branch.groups.filter { $0.id != base }) { group in
                    choice(group.id, title: group.heading, card: card)
                }
            }
        }
    }

    private func choice(_ id: ChapterMap.GroupID, title: String, card: ChapterMap.Card) -> some View {
        Button {
            draft.grouping = .existing(id)
        } label: {
            HStack {
                Text(title)
                Spacer()
                if id == card.groupID { Text("当前").font(.footnote) }
                if draft.grouping == .existing(id) { Image(systemName: "checkmark").accessibilityLabel("已选") }
            }.frame(minHeight: 44)
        }
        .disabled(id == card.groupID)
    }

    @ViewBuilder private func connection(_ card: ChapterMap.Card) -> some View {
        Section("甲 · 从这张卡出发") {
            ChapterMapEndpoint(review: draft.review, card: card)
        }
        Section("我的关系 · 仅存本机") {
            Picker("关系", selection: $draft.kind) {
                ForEach([OrganizationRelation.Kind.support, .contrast, .prerequisite, .example], id: \.self) { kind in
                    Text(kind.name).tag(kind)
                }
            }.pickerStyle(.segmented)
            Label(draft.kind.reading, systemImage: draft.kind == .contrast ? "arrow.left.arrow.right" : "arrow.right")
                .font(.headline)
        }
        if let id = draft.destination, let selected = map[id] {
            Section("乙 · 已选择") {
                ChapterMapEndpoint(review: draft.review, card: selected, complete: true)
                if !draft.review.canConnect(draft.kind, from: card.id, to: id) {
                    Text("两张卡之间已有这条关系。").foregroundStyle(.orange)
                }
                Button("重新选择") { draft.destination = nil }
            }
        } else {
            Section("乙 · 选择另一张原卡") {
                ForEach(map.cards) { other in
                    if other.id != card.id {
                        Button { draft.destination = other.id } label: {
                            ChapterMapEndpoint(review: draft.review, card: other)
                        }.accessibilityIdentifier("map.destination")
                    }
                }
            }
        }
    }
}
