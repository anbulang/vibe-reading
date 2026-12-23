import SwiftUI

struct ConversationExcerptLayout {
    enum Space: Equatable {
        case scrolled, limited, regular

        init(height: CGFloat, offset: CGFloat) {
            // 在历史中段改变顶部内容高度，会把正在看的消息挪出视口。
            if offset > 1 { self = .scrolled }
            else { self = height < 320 ? .limited : .regular }
        }
    }

    private(set) var space = Space.regular
    private(set) var compact = false
    var showDetails = false

    mutating func update(_ space: Space, editing: Bool) {
        self.space = space
        guard space != .scrolled else { return }
        let next = editing && space == .limited
        if compact != next {
            compact = next
            showDetails = false
        }
    }
}

struct ConversationExcerptBar: View {
    let card: ReadingCard
    let expanded: Bool
    let toggle: () -> Void
    let locate: () -> Void

    private var needsReview: Bool { card.source.text?.needsReview == true }
    private var page: Int { card.source.page.index + 1 }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Capsule().fill(card.displayHighlight.map { Color(uiColor: $0.color) } ?? .secondary)
                        .frame(width: 3, height: 20)
                    if needsReview {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 15)).foregroundStyle(.orange)
                    }
                    Group {
                        if expanded {
                            ViewThatFits(in: .horizontal) {
                                Text("收起摘录")
                                Text("收起").minimumScaleFactor(0.8)
                            }
                        } else {
                            Text(card.source.title)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起摘录" : "展开摘录，\(card.source.title)")
            .accessibilityValue(needsReview ? "请核对原文" : "")
            .accessibilityIdentifier("chat.excerpt")
            Button(action: locate) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        Text("第 \(page) 页")
                        Image(systemName: "arrow.up.right")
                    }
                    HStack(spacing: 3) {
                        Text(verbatim: String(page))
                            .font(.caption2.monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .medium))
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("回到第 \(page) 页原文")
            .accessibilityIdentifier("chat.source")
        }
        .font(.subheadline)
    }
}

struct ConversationPane: View {
    let session: ReaderSession
    let card: ReadingCard
    let wide: Bool
    let edit: () -> Void
    @FocusState private var editing: Bool
    @State private var expanded = false
    @State private var excerpt = ConversationExcerptLayout()
    @State private var follow = ConversationScroll()
    @State private var scroll = ScrollPosition(edge: .bottom)
    @State private var scrolling = false
    @State private var settingsOpen = false
    @State private var citation: ConversationCitation?
    private var chat: CardConversation { card.conversation }
    private var mode: ReadingCard.ConversationMode { card.conversationMode(session.cloudSettings) }
    private var accent: Color {
        card.hasExplanation ? Color(uiColor: HighlightColor.aurora.color) : .accentColor
    }
    private var title: String {
        if let customTitle = card.customTitle { return customTitle }
        guard let text = card.source.text else { return "手写笔记" }
        if mode == .local, let script = LocalExplanation.Script(quote: text.quote) { return script.title }
        return "选段解释"
    }

    var body: some View {
        VStack(spacing: 0) {
            header(showsNewReply: follow.showsNewReply)
            history
            composer
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .sheet(isPresented: $settingsOpen) { CloudSettingsView(settings: session.cloudSettings) }
        .sheet(item: $citation) { item in citationPreview(item.anchor) }
        .onChange(of: editing) { _, focused in
            excerpt.update(excerpt.space, editing: focused)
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
            modeButton
            CardActions(session: session, card: card, wide: wide, inConversation: true) {
                editing = false
                edit()
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(minHeight: 62)
    }

    private func showSettings() {
        editing = false
        settingsOpen = true
    }

    private var modeButton: some View {
        let label: (title: String, short: String, id: String) = switch mode {
        case .local: ("离线模拟", "模拟", "chat.local")
        case .choose: ("选择模式", "设置", "chat.choose")
        case .cloud: ("AI 解释", "AI", "chat.cloud")
        case .closed: ("AI 已关闭", "已关", "chat.closed")
        case .newService: ("地址已变更", "变更", "chat.newService")
        }
        return Button(action: showSettings) {
            ViewThatFits(in: .horizontal) {
                Text(label.title).fixedSize()
                Text(label.short).fixedSize()
                Image(systemName: "gearshape").font(.system(size: 19))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(accent).padding(.horizontal, 10).padding(.vertical, 5)
            .background(accent.opacity(0.1), in: Capsule())
            .frame(minWidth: 44, maxWidth: 100, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.title)
        .accessibilityHint("打开云端文字辅助设置")
        .accessibilityIdentifier(label.id)
        .layoutPriority(2)
    }

    private func nearEnd(_ geometry: ScrollGeometry) -> Bool {
        geometry.contentSize.height - geometry.visibleRect.maxY <= 16
    }

    private var history: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: excerpt.compact && !excerpt.showDetails ? 0 : 18) {
                    if excerpt.compact {
                        ConversationExcerptBar(card: card, expanded: excerpt.showDetails,
                                               toggle: { excerpt.showDetails.toggle() }, locate: locateSource)
                    }
                    if !excerpt.compact || excerpt.showDetails { source }
                    Divider()
                }
                ForEach(chat.messages) { message in
                    if let prompt = message.cloud {
                        let original = prompt.origin.source.anchor
                        if original != card.source.text, message.role == .reader || prompt.readerID == nil {
                            reference(.init(anchor: original, title: "当时的选段", position: nil))
                        }
                    } else if let quote = message.excerpt, quote != card.source.text?.quote {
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
                conversationActions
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
        .onScrollGeometryChange(for: ConversationExcerptLayout.Space.self) { geometry in
            .init(height: geometry.containerSize.height, offset: geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, space in
            excerpt.update(space, editing: editing)
        }
        .onChange(of: chat.messages.count) { previous, count in
            guard count > previous else { return }
            if follow.messagesAdded(chat.messages[previous...], scrolling: scrolling) { scroll.scrollTo(edge: .bottom) }
        }
        .onChange(of: chat.failed) { _, failed in
            if failed && follow.followsLatest && !scrolling { scroll.scrollTo(edge: .bottom) }
        }
    }

    @ViewBuilder private var conversationActions: some View {
        if chat.pendingID != nil {
            ProgressView(chat.cloud == nil ? "正在准备示例…" : "正在解释…").font(.footnote)
        } else if chat.failed {
            VStack(alignment: .leading, spacing: 4) {
                Label(chat.cloudFailure?.localizedDescription ?? "上次的解释未完成", systemImage: "exclamationmark.circle")
                    .font(.callout)
                if !session.readOnly {
                    if chat.cloud == nil {
                        retryButton
                        if card.source.text != nil { explainButton }
                    } else {
                        switch session.cloudRetryState(cardID: card.id) {
                        case .enable: enableButton
                        case .ready, .confirm: retryButton
                        case .restart:
                            Text("请核对当前服务和选段后重新解释，原问题会保留。").font(.callout)
                            explainButton
                        }
                        Button("放弃本次重试，另问") { session.abandonRetry(cardID: card.id) }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("chat.abandon")
                    }
                }
            }
        } else if !session.readOnly && card.source.text != nil {
            switch mode {
            case .closed:
                Text("云端文字辅助已关闭。可以查看历史、编辑草稿。").font(.callout)
                enableButton
            case .newService:
                Text("服务地址已更换，请先重新解释当前选段。").font(.callout)
                explainButton
            case .local, .choose:
                explainButton
            case .cloud:
                if chat.cloud?.origin.source.anchor != card.source.text || chat.messages.isEmpty { explainButton }
            }
        }
    }

    private var explainButton: some View {
        Button("用 AI 解释这段", systemImage: "sparkles") {
            editing = false
            session.requestCloudExplanation(cardID: card.id)
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("chat.explain")
    }

    private var enableButton: some View {
        Button("核对并开启云端文字辅助", systemImage: "cloud", action: showSettings)
            .frame(minHeight: 44)
            .accessibilityIdentifier("chat.enable")
    }

    private var retryButton: some View {
        Button("重试", systemImage: "arrow.clockwise") {
            editing = false
            session.retryExplanation(cardID: card.id)
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("chat.retry")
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

    private func locateSource() {
        editing = false
        session.controller?.locateCard(card.id, collapseSidebar: !wide)
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).padding(.top, 6)
            Button {
                if excerpt.compact { excerpt.showDetails = false }
                else { expanded.toggle() }
            } label: {
                Text(card.source.title).font(.system(.body, design: .serif))
                    .multilineTextAlignment(.leading).lineSpacing(4).lineLimit(excerpt.compact || expanded ? nil : 4)
                    .padding(.leading, 13).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) {
                        Capsule().fill(card.displayHighlight.map { Color(uiColor: $0.color) } ?? .secondary).frame(width: 3)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("chat.quote")
            if !excerpt.compact {
                HStack(spacing: 10) {
                    Text("第 \(card.source.page.index + 1) 页")
                    Button(action: locateSource) {
                        HStack(spacing: 4) { Text("回到原文"); Image(systemName: "arrow.up.right") }
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("chat.source")
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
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
                Image(systemName: message.isExplanation ? "sparkles" : "info.circle")
                    .foregroundStyle(accent).padding(.top, 9).accessibilityHidden(true)
            }
            VStack(alignment: reader ? .trailing : .leading, spacing: 5) {
                // 纯示例沿用紧凑布局，混合对话中逐条标明来源。
                if chat.cloud != nil {
                    let origin = message.cloud == nil ? "离线模拟" : (reader ? "AI 对话" : "AI 解释")
                    Text(reader ? "我 · \(origin)" : origin).font(.caption).foregroundStyle(.secondary)
                }
                Text(verbatim: text).lineSpacing(4).textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(reader ? Color.accentColor.opacity(0.14) : Color(uiColor: .systemBackground),
                                in: .rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.quaternary, lineWidth: reader ? 0 : 0.6))
                    .accessibilityIdentifier(reader ? "chat.question" : "chat.reply")
                ForEach(message.citations) { item in reference(item) }
            }
            if !reader { Spacer(minLength: 4) }
        }
    }

    @ViewBuilder private func reference(_ item: ConversationCitation) -> some View {
        let anchor = item.anchor
        if anchor.valid, !anchor.needsReview, let book = session.book,
           anchor.page.bookID == book.id, anchor.page.index < book.pageCount {
            Button {
                editing = false
                citation = item
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Label("\(item.title) · 第 \(anchor.page.index + 1) 页", systemImage: "text.quote")
                        .font(.subheadline.weight(.medium))
                    Text(verbatim: anchor.quote).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(item.position == nil ? 3 : 1)
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("\(item.title)，第 \(anchor.page.index + 1) 页，\(anchor.quote)")
            .accessibilityIdentifier(item.position.map { "chat.citation.\($0)" } ?? "chat.original")
        } else {
            Label("请核对原文", systemImage: "exclamationmark.circle").font(.caption)
        }
    }

    private func citationPreview(_ anchor: TextAnchor) -> some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: anchor.quote).font(.system(.body, design: .serif))
                    .lineSpacing(6).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                    .accessibilityIdentifier("citation.quote")
            }
            .navigationTitle("第 \(anchor.page.index + 1) 页原文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回对话") { citation = nil }.accessibilityIdentifier("citation.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("回到原文") {
                        citation = nil
                        if session.controller?.locateCitation(anchor) == true && !wide { session.viewingCitation = true }
                    }
                    .accessibilityIdentifier("citation.locate")
                }
            }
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
            .disabled(chat.pendingID != nil || chat.failed || chat.draft.libraryNameKey.isEmpty ||
                      (mode != .local && mode != .cloud))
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
