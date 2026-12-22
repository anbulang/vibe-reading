import SwiftUI

struct CardActions: View {
    let session: ReaderSession
    let card: ReadingCard
    let wide: Bool
    let inConversation: Bool
    let edit: () -> Void

    var body: some View {
        Menu {
            Button("编辑卡片", systemImage: "square.and.pencil") {
                session.controller?.selection.cancel()
                edit()
            }
            if card.source.text != nil {
                Button("调整选段", systemImage: "selection.pin.in.out") {
                    session.controller?.adjustSelection(for: card.id, collapseSidebar: !wide)
                }
                Section {
                    if let selected = card.displayHighlight {
                        palette(selected)
                        if card.hasDetails {
                            Button(card.menuState.unmarkTitle, systemImage: "minus.circle") {
                                session.removeHighlight(card.id)
                            }
                        }
                    } else {
                        Button("重新标记", systemImage: "highlighter") { session.remark(card.id) }
                    }
                }
            }
            Section {
                Button(card.menuState.deleteTitle, systemImage: "trash", role: .destructive) {
                    session.deleteCard(card.id)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!session.canManageCards)
        .accessibilityLabel("卡片操作")
        .accessibilityIdentifier(inConversation ? "chat.actions" : "card.actions")
    }

    private func palette(_ selected: HighlightColor) -> some View {
        Menu {
            Picker("标记颜色", selection: Binding(get: { selected }, set: { color in
                session.controller?.selection.cancel()
                session.changeHighlight(color, on: card.id)
            })) {
                ForEach(HighlightColor.allCases.filter { $0 != .aurora || card.hasExplanation }, id: \.self) { color in
                    Label {
                        Text(color.label)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(Color(uiColor: color.color))
                    }.tag(color)
                }
            }
        } label: {
            Label("标记颜色", systemImage: "paintpalette")
        }
    }
}

struct CardEditor: View {
    let session: ReaderSession
    let card: ReadingCard
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var note: String

    init(session: ReaderSession, card: ReadingCard) {
        self.session = session
        self.card = card
        _title = State(initialValue: card.customTitle ?? "")
        _note = State(initialValue: card.note ?? "")
    }

    private var changed: Bool {
        title != (card.customTitle ?? "") || note != (card.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("标题") {
                    TextField("给这张卡起个名字", text: $title)
                        .accessibilityIdentifier("card.title")
                }
                Section("我的备注") {
                    TextEditor(text: $note)
                        .frame(minHeight: 124)
                        .accessibilityLabel("我的备注")
                        .accessibilityIdentifier("card.note")
                }
                Section("第 \(card.source.page.index + 1) 页 · \(card.source.text == nil ? "手写" : "原文")") {
                    if let source = card.source.text {
                        Text(source.quote).lineSpacing(4).foregroundStyle(.secondary)
                    } else if let ink = card.attachments.first {
                        InkPreview(copy: ink, height: 108)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("编辑卡片")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(changed)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("card.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        session.editCard(card.id, title: title, note: note)
                        dismiss()
                    }
                    .disabled(!changed || session.editableCard(card.id) == nil)
                    .accessibilityIdentifier("card.save")
                }
            }
        }
    }
}

struct CardNote: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("我的备注", systemImage: "note.text")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(text).font(.subheadline).lineSpacing(3).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }
}

struct RemovalBanner: View {
    let session: ReaderSession

    var body: some View {
        if let item = session.removals.last {
            HStack(spacing: 14) {
                Text(item.message).font(.callout)
                Button {
                    session.undoRemoval()
                } label: {
                    Label("撤销", systemImage: "arrow.uturn.backward")
                        .font(.callout.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!session.canManageCards)
                .accessibilityIdentifier("card.undo")
            }
            .padding(.horizontal, 18).padding(.vertical, 2)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(.quaternary))
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        }
    }
}
