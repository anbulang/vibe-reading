import SwiftUI

struct CardList: View {
    let session: ReaderSession
    let wide: Bool
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var firstVisible: UUID?
    @State private var scrollOffset: CGFloat = 0
    @State private var frames: [UUID: CGRect] = [:]
    @State private var restoring: CardListPosition?
    @State private var editingCard: ReadingCard?

    var body: some View {
        ZStack {
            list
                .opacity(session.activeCardID == nil ? 1 : 0)
                .allowsHitTesting(session.activeCardID == nil)
                .accessibilityHidden(session.activeCardID != nil)
            if case let .conversation(id) = session.sidebar, let card = session.record.cards[id] {
                ConversationPane(session: session, card: card, wide: wide) { editingCard = card }
                    .id(id)
            }
        }
        .disabled(session.tools.activity == .drawing)
        .sheet(item: $editingCard, onDismiss: {
            if session.tools.activity == .editing { session.tools.activity = .idle }
        }) { card in
            CardEditor(session: session, card: card)
                .onAppear { session.tools.activity = .editing }
        }
    }

    private var list: some View {
        let cards = session.chapterItems
        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                // 保留列表的高度和滚动位置，避免透明的关闭按钮与对话菜单共用点按区域。
                if session.activeCardID == nil {
                    Text("本章卡片").font(.title3.bold())
                    Text("\(cards.count)").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .foregroundStyle(.secondary).background(.quaternary, in: Capsule())
                    Spacer()
                    Button { session.showsSidebar = false } label: {
                        Image(systemName: "xmark").font(.callout.bold()).frame(width: 44, height: 44)
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("收起卡片").accessibilityIdentifier("cards.close")
                }
            }
            .padding(.leading, 20).padding(.trailing, 8).frame(height: 64)
            if cards.isEmpty {
                ContentUnavailableView("还没有卡片", systemImage: "rectangle.stack",
                                       description: Text("用笔点选文字，或用手指长按。\n松开即标黄，选段会保存在这里。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(cards) { card in
                            row(card)
                                .id(card.id)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("cardStack")) } action: { rect in
                                    frames[card.id] = rect
                                    if restoring?.top == card.id { alignToCard(rect) }
                                }
                                .onDisappear { frames.removeValue(forKey: card.id) }
                        }
                    }
                    .coordinateSpace(name: "cardStack")
                    .scrollTargetLayout()
                    .padding(.horizontal, 16).padding(.bottom, 36)
                }
                .id(session.cardChapter?.id)
                .scrollPosition($position)
                .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { ids in
                    firstVisible = cards.first { ids.contains($0.id) }?.id
                }
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top }
                    action: { _, y in scrollOffset = y }
                .onScrollPhaseChange { _, phase in
                    if phase == .tracking || phase == .interacting { restoring = nil }
                    if phase == .idle { rememberScroll() }
                }
                .onAppear { restoreList(cards) }
                .onChange(of: wide) { restoreList(cards) }
                .onChange(of: session.cardReveal) { _ = revealCard(in: cards) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func restoreList(_ cards: [ReadingCard]) {
        restoring = nil
        if revealCard(in: cards) { return }
        guard let previous = session.record.listPosition, cards.contains(where: { $0.id == previous.top }) else {
            position.scrollTo(edge: .top)
            return
        }
        // 先让惰性列表显示目标卡片，再按新宽度下的实际卡高恢复卡内偏移。
        position.scrollTo(id: previous.top, anchor: .top)
        guard previous.relativeToCard == true, previous.offset > 0 else { return }
        restoring = previous
        if let rect = frames[previous.top] { alignToCard(rect) }
    }

    // 只消费一次明确的选中请求。之后手动滚动列表或更新草稿不会把卡片拉回去。
    private func revealCard(in cards: [ReadingCard]) -> Bool {
        guard let request = session.cardReveal, cards.contains(where: { $0.id == request.id }) else { return false }
        restoring = nil
        session.cardReveal = nil
        position.scrollTo(id: request.id, anchor: .top)
        return true
    }

    private func alignToCard(_ rect: CGRect) {
        guard let restoring, rect.height > 0 else { return }
        self.restoring = nil
        position.scrollTo(y: rect.minY + min(restoring.offset, max(0, rect.height - 44)))
    }

    private func rememberScroll() {
        guard restoring == nil, let first = firstVisible, let rect = frames[first] else { return }
        session.rememberList(top: first, offset: max(0, scrollOffset - rect.minY))
    }

    private func cardIdentifier(_ card: ReadingCard) -> String {
        #if DEBUG
        if DebugFixture.current != nil, card.source.page.index == 0,
           card.source.text?.quote == "The targets are shifted by one token." { return "card.sample" }
        #endif
        return "card." + card.id.uuidString
    }

    private func row(_ card: ReadingCard) -> some View {
        let color = card.displayHighlight
        let tint = color.map { Color(uiColor: $0.color) } ?? .secondary
        let focused = session.focusedCardID == card.id
        let locate: () -> Void = { session.controller?.locateCard(card.id, collapseSidebar: !wide) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if card.hasExplanation {
                    Image(systemName: "sparkles").foregroundStyle(Color(uiColor: HighlightColor.aurora.color))
                        .accessibilityLabel("已有解释").accessibilityIdentifier("card.explained")
                } else {
                    let icon = card.source.text == nil ? "pencil.line" : (color == nil ? "text.quote" : "highlighter")
                    Image(systemName: icon).foregroundStyle(tint)
                }
                Text("第 \(card.source.page.index + 1) 页").font(.subheadline).foregroundStyle(.secondary)
                    .onTapGesture { locate() }
                Spacer()
                CardActions(session: session, card: card, wide: wide, inConversation: false) {
                    editingCard = card
                }
            }
            if let title = card.customTitle {
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { locate() }
            }
            Button { locate() } label: {
                Text(card.source.title).multilineTextAlignment(.leading)
                    .lineSpacing(4).padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { Capsule().fill(tint).frame(width: 4) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(cardIdentifier(card))
            .accessibilityHint("定位到书页上的原文")
            .accessibilityAddTraits(focused ? .isSelected : [])
            if let note = card.note { CardNote(text: note).onTapGesture { locate() } }
            CardAttachments(session: session, card: card, wide: wide)
            if card.source.text?.needsReview == true {
                Label("请核对原文", systemImage: "text.magnifyingglass").font(.caption).foregroundStyle(.orange)
            }
            Button {
                rememberScroll()
                session.openExplanation(cardID: card.id)
            } label: {
                HStack {
                    Image(systemName: card.chat == nil ? "sparkles" : "bubble.left.and.text.bubble.right")
                    Text(card.menuState.conversationTitle)
                    Spacer()
                    if !card.conversation.draft.isEmpty { Text("有草稿").foregroundStyle(.secondary) }
                    Image(systemName: "chevron.right").font(.caption)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .font(.subheadline)
            .accessibilityIdentifier("card.open")
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 5)
        .background {
            RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .systemBackground))
                .contentShape(Rectangle()).onTapGesture { locate() }.accessibilityHidden(true)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(focused ? Color.accentColor : Color(uiColor: .quaternaryLabel),
                              lineWidth: focused ? 2 : 0.6)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.03), radius: 4, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("row." + cardIdentifier(card))
    }
}
