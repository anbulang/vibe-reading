import SwiftUI

struct ConversationPane: View {
    let session: ReaderSession
    let card: ReadingCard
    let wide: Bool
    let edit: () -> Void
    @FocusState private var editing: Bool
    @State private var expanded = false
    @State private var follow = ConversationScroll()
    @State private var scroll = ScrollPosition(edge: .bottom)
    @State private var scrolling = false
    private var chat: CardConversation { card.conversation }
    private var accent: Color {
        card.hasExplanation ? Color(uiColor: HighlightColor.aurora.color) : .accentColor
    }
    private var title: String {
        if let customTitle = card.customTitle { return customTitle }
        guard let text = card.source.text else { return "手写笔记" }
        return LocalExplanation.Script(quote: text.quote)?.title ?? "选段解释"
    }

    var body: some View {
        VStack(spacing: 0) {
            header(showsNewReply: follow.showsNewReply)
            history
            composer
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .onChange(of: editing) { _, focused in
            if focused && session.tools.activity == .idle { session.tools.activity = .editing }
            if !focused && session.tools.activity == .editing { session.tools.activity = .idle }
            if focused && follow.followsLatest { scroll.scrollTo(edge: .bottom) }
        }
        .onDisappear { if session.tools.activity == .editing { session.tools.activity = .idle } }
    }

    func header(showsNewReply: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                editing = false
                session.closeConversation()
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("本章卡片", systemImage: "chevron.left")
                    Image(systemName: "chevron.left")
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("本章卡片")
            .accessibilityIdentifier("chat.back")
            Spacer(minLength: 0)
            #if DEBUG
            if let fixture = DebugFixture.current, fixture.hasDelayedReply, chat.pendingID != nil {
                Button("回复") { fixture.deliverReply(session, card: card) }
                    .accessibilityIdentifier("sample.reply")
            }
            #endif
            // 复用顶栏空位，键盘收放时不占用或遮住历史消息的可视区域。
            if showsNewReply { newReplyButton }
            ViewThatFits(in: .horizontal) {
                Text("模拟解释")
                Text("模拟")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(accent).padding(.horizontal, 10).padding(.vertical, 5)
            .background(accent.opacity(0.1), in: Capsule())
            .accessibilityLabel("模拟解释")
            .accessibilityIdentifier("chat.local")
            .layoutPriority(2)
            CardActions(session: session, card: card, wide: wide, inConversation: true) {
                editing = false
                edit()
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(minHeight: 62)
    }

    private func nearEnd(_ geometry: ScrollGeometry) -> Bool {
        geometry.contentSize.height - geometry.visibleRect.maxY <= 16
    }

    private var history: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                source
                Divider()
                ForEach(chat.messages) { message in
                    if let quote = message.excerpt, quote != card.source.text?.quote {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("当时的选段", systemImage: "text.quote").font(.caption.weight(.medium))
                            Text(quote).font(.callout).textSelection(.enabled)
                        }
                        .foregroundStyle(.secondary)
                    } else if message.excerpt != nil, message.id != chat.messages.first?.id {
                        Text("当前选段").font(.caption).foregroundStyle(.secondary)
                    }
                    bubble(message)
                }
                if chat.pendingID != nil {
                    ProgressView("正在准备示例…").font(.footnote)
                } else if chat.failed {
                    Label("上次的解释未完成", systemImage: "exclamationmark.circle").font(.callout)
                    Button("重试", systemImage: "arrow.clockwise") { session.retryExplanation(cardID: card.id) }
                        .accessibilityIdentifier("chat.retry")
                }
                Color.clear.frame(height: 4)
            }
            .padding(.horizontal, 20)
        }
        .accessibilityIdentifier("chat.history")
        .scrollDismissesKeyboard(.interactively)
        .scrollPosition($scroll)
        .onScrollPhaseChange { _, phase, context in
            let moved = scrolling
            scrolling = phase == .interacting || phase == .decelerating
            if scrolling || moved {
                follow.positionChanged(nearEnd: nearEnd(context.geometry), userMoved: true)
            }
        }
        .onScrollGeometryChange(for: Bool.self) { nearEnd($0) } action: { _, atEnd in
            follow.positionChanged(nearEnd: atEnd, userMoved: scrolling)
        }
        .onChange(of: chat.messages.count) { previous, count in
            guard count > previous else { return }
            if follow.messagesAdded(chat.messages[previous...], scrolling: scrolling) { scroll.scrollTo(edge: .bottom) }
        }
    }

    private var newReplyButton: some View {
        Button {
            follow.returnToLatest()
            scroll.scrollTo(edge: .bottom)
        } label: {
            ViewThatFits(in: .horizontal) {
                Label("有新回复", systemImage: "arrow.down")
                Text("有新回复")
                Image(systemName: "arrow.down").font(.system(size: 20, weight: .semibold))
            }
            .font(.subheadline.weight(.medium))
            .frame(minWidth: 34, minHeight: 34)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        .accessibilityLabel("有新回复")
        .accessibilityIdentifier("chat.newReply")
        .layoutPriority(1)
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).padding(.top, 6)
            Button { expanded.toggle() } label: {
                Text(card.source.title).font(.system(.body, design: .serif))
                    .multilineTextAlignment(.leading).lineSpacing(4).lineLimit(expanded ? nil : 4)
                    .padding(.leading, 13).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) {
                        Capsule().fill(card.displayHighlight.map { Color(uiColor: $0.color) } ?? .secondary).frame(width: 3)
                    }
            }
            .buttonStyle(.plain)
            HStack(spacing: 10) {
                Text("第 \(card.source.page.index + 1) 页")
                Button {
                    editing = false
                    session.controller?.locateCard(card.id, collapseSidebar: !wide)
                } label: {
                    HStack(spacing: 4) { Text("回到原文"); Image(systemName: "arrow.up.right") }
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("chat.source")
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if let note = card.note { CardNote(text: note) }
            CardAttachments(session: session, card: card, wide: wide)
            if card.source.text?.needsReview == true {
                Label("请核对原文", systemImage: "text.magnifyingglass").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func bubble(_ message: CardConversation.Message) -> some View {
        let reader = message.role == .reader
        let text = card.displayText(for: message, saveFailed: session.saveFailed)
        return HStack(alignment: .top, spacing: 9) {
            if reader { Spacer(minLength: 28) }
            else {
                Image(systemName: LocalExplanation.providesContent(message.text) ? "sparkles" : "info.circle")
                    .foregroundStyle(accent).padding(.top, 9).accessibilityHidden(true)
            }
            Text(text).lineSpacing(4).textSelection(.enabled)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(reader ? Color.accentColor.opacity(0.14) : Color(uiColor: .systemBackground),
                            in: .rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.quaternary, lineWidth: reader ? 0 : 0.6))
                .accessibilityIdentifier(reader ? "chat.question" : "chat.reply")
            if !reader { Spacer(minLength: 4) }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 0) {
            TextField("继续提问…", text: Binding(get: {
                session.record.cards[card.id]?.conversation.draft ?? ""
            }, set: { session.setDraft($0, cardID: card.id) }), axis: .vertical)
            .focused($editing)
            .lineLimit(1...4).textFieldStyle(.plain)
            .padding(.leading, 15).padding(.vertical, 12)
            .accessibilityIdentifier("chat.draft")
            Button {
                session.sendFollowUp(cardID: card.id)
                editing = false
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 29))
                    .frame(width: 48, height: 48)
            }
            .disabled(chat.pendingID != nil || chat.failed || chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("发送").accessibilityIdentifier("chat.send")
        }
        .disabled(session.readOnly)
        .background(Color(uiColor: .systemBackground), in: .rect(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(editing ? Color.accentColor : .secondary.opacity(0.25)))
        // 键盘弹出时，右侧的辅助触控悬浮球会贴在输入栏旁。给整颗发送按钮留出可点区域。
        .padding(.leading, 14)
        .padding(.trailing, editing ? 96 : 14)
        .padding(.top, 10).padding(.bottom, 20)
    }
}
