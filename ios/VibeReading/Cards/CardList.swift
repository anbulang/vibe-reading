import SwiftUI

struct CardList: View {
    let session: ReaderSession
    let wide: Bool
    let openSettings: () -> Void
    let edit: (UUID) -> Void
    @State private var position = ScrollPosition(idType: UUID.self)
    private struct RowFrame: Equatable {
        let content: CGRect
        let displayedY: CGFloat?
    }
    @State private var viewport: ScrollGeometry?
    @State private var frames: [UUID: RowFrame] = [:]
    @State private var restoring: CardListPosition?

    var body: some View {
        ZStack {
            list
                .opacity(session.activeCardID == nil ? 1 : 0)
                .allowsHitTesting(session.activeCardID == nil)
                .accessibilityHidden(session.activeCardID != nil)
            if case let .conversation(id) = session.sidebar, let card = session.record.cards[id] {
                ConversationPane(session: session, card: card, wide: wide, openSettings: openSettings) { edit(card.id) }
                    .id(id)
            }
        }
        .disabled(session.tools.activity == .drawing)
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
                    LazyVStack(spacing: CardListPosition.rowSpacing) {
                        ForEach(cards) { card in
                            let isAnchor = restoring?.top == card.id
                            row(card)
                                .id(card.id)
                                .onGeometryChange(for: RowFrame.self) { row in
                                    RowFrame(content: row.frame(in: .named("cardStack")),
                                             displayedY: isAnchor ? row.frame(in: .scrollView).minY : nil)
                                } action: { frame in
                                    frames[card.id] = frame
                                    if isAnchor { alignToCard() }
                                }
                                .onDisappear { frames.removeValue(forKey: card.id) }
                        }
                    }
                    .coordinateSpace(name: "cardStack")
                    .scrollTargetLayout()
                    .padding(.horizontal, 16).padding(.bottom, 36)
                }
                .id(session.cardChapter?.pages)
                .scrollPosition($position, anchor: .top)
                .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
                    viewport = geometry
                    alignToCard()
                }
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
        // 前面的长卡片测量后可能改变目标位置。只在读者开始滚动前跟随这张卡。
        restoring = previous
        position.scrollTo(id: previous.top, anchor: .top)
    }

    // 只消费一次明确的选中请求。之后手动滚动列表或更新草稿不会把卡片拉回去。
    private func revealCard(in cards: [ReadingCard]) -> Bool {
        guard let request = session.cardReveal, cards.contains(where: { $0.id == request.id }) else { return false }
        restoring = nil
        session.cardReveal = nil
        position.scrollTo(id: request.id, anchor: .top)
        return true
    }

    private func alignToCard() {
        guard let restoring, let row = frames[restoring.top], let displayedY = row.displayedY,
              let viewport, session.showsSidebar, session.activeCardID == nil else { return }
        let top = viewport.contentOffset.y + viewport.contentInsets.top
        let limit = viewport.contentSize.height + viewport.contentInsets.top + viewport.contentInsets.bottom
            - viewport.containerSize.height
        guard let y = restoring.scrollTarget(frame: row.content, displayedY: displayedY,
                                              viewportTop: top, limit: limit) else { return }
        position.scrollTo(y: y)
    }

    private func rememberScroll() {
        guard restoring == nil, let viewport else { return }
        let top = viewport.contentOffset.y + viewport.contentInsets.top
        guard let row = CardListPosition.atTop(in: frames.mapValues(\.content), viewportTop: top) else { return }
        session.rememberList(top: row.top, offset: row.offset)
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
                    edit(card.id)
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
            if let item = card.acceptedSupplement {
                AcceptedSupplement(card: card, item: item)
            }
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

struct AcceptedSupplement: View {
    let card: ReadingCard
    let item: OrganizationItem

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("AI 补充 · 已采纳", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.purple)
            Text(item.title).font(.headline)
            Text(item.summary)
            if let original = item.anchors.first, card.source.text != original {
                Text("原选段已调整 · 采纳时的依据").font(.caption).foregroundStyle(.orange)
                Text(original.quote).font(.callout).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
