import Foundation

enum Sidebar: Equatable { case cards, conversation(UUID) }

/// 只在读者离开底部后暂停跟随。回复换行、键盘和布局变化也会改变底部距离。
struct ConversationScroll {
    private(set) var followsLatest = true
    private(set) var showsNewReply = false

    mutating func positionChanged(nearEnd: Bool, userMoved: Bool) {
        if nearEnd { returnToLatest() }
        else if userMoved { followsLatest = false }
    }

    mutating func messagesAdded(_ messages: ArraySlice<CardConversation.Message>, scrolling: Bool = false) -> Bool {
        guard !messages.isEmpty else { return false }
        // 刚开始上翻时，滚动阶段比底部距离先变化。本地回答也可能与问题同帧到达。
        if (followsLatest && !scrolling) || messages.contains(where: { $0.role == .reader }) {
            returnToLatest()
            return true
        }
        followsLatest = false
        showsNewReply = true
        return false
    }

    mutating func returnToLatest() {
        followsLatest = true
        showsNewReply = false
    }
}

struct CardListPosition: Codable, Sendable, Equatable {
    let top: UUID
    let offset: CGFloat
    // 早期原型保存的是列表绝对距离。缺少该标记时仅按卡片 ID 找回。
    var relativeToCard: Bool? = true

    static let rowSpacing: CGFloat = 14

    // 惰性列表重排时，可见 ID 的回调可能仍指向旧首卡。只采信实际与顶边相交或紧随间距的卡片。
    static func atTop(in frames: [UUID: CGRect], viewportTop: CGFloat) -> Self? {
        let candidates = frames.lazy.filter { _, frame in
            frame.height > 0 && frame.maxY > viewportTop + 1 && frame.minY <= viewportTop + rowSpacing + 1
        }
        guard let row = candidates.min(by: { $0.value.minY < $1.value.minY }) else { return nil }
        let distance = viewportTop - row.value.minY
        return Self(top: row.key, offset: distance >= 1 ? distance : 0)
    }

    // 滚动视图与惰性卡片的坐标取整方式不同。不到一点的差值视为卡片顶端。
    var needsOffset: Bool { relativeToCard == true && offset.isFinite && offset >= 1 }

    func scrollTarget(frame: CGRect, displayedY: CGFloat, viewportTop: CGFloat, limit: CGFloat) -> CGFloat? {
        // 卡片与滚动容器分别回报布局。两个坐标相符时，才使用这次测量。
        guard frame.height > 0, limit > 0, abs(frame.minY - displayedY - viewportTop) < 1 else { return nil }
        let inset = needsOffset ? min(offset, max(0, frame.height - 44)) : 0
        let target = min(limit, max(0, frame.minY + inset))
        return abs(target - viewportTop) >= 1 ? target : nil
    }
}
struct CardConversation: Codable, Equatable, Sendable {
    struct Message: Identifiable, Codable, Equatable, Sendable {
        enum Role: String, Codable { case reader, assistant }
        var id = UUID()
        let role: Role
        let text: String
        // 每次选段变化后只在第一条消息记录当时的引文。
        var excerpt: String?
    }
    var messages: [Message] = []
    var draft = ""
    var pendingID: UUID?
    var pendingQuote: String?
    var failed = false

    mutating func rememberSource(_ quote: String) {
        if (failed || pendingID != nil) && pendingQuote == nil { pendingQuote = quote }
        if !messages.isEmpty, messages[0].excerpt == nil {
            messages[0].excerpt = quote
        }
    }

    mutating func append(_ role: Message.Role, text: String, quote: String?) {
        if let quote, !quote.isEmpty { rememberSource(quote) }
        let previous = messages.last { $0.excerpt != nil }?.excerpt
        let excerpt = quote == previous || quote?.isEmpty == true ? nil : quote
        messages.append(.init(role: role, text: text, excerpt: excerpt))
    }
}

#if canImport(UIKit)
extension ReaderSession {
    var sidebar: Sidebar { activeCardID.map(Sidebar.conversation) ?? .cards }

    func rememberList(top: UUID, offset: CGFloat) {
        guard activeCardID == nil, !readOnly, !busy, offset.isFinite, record.cards[top] != nil else { return }
        let value = CardListPosition(top: top, offset: offset >= 1 ? offset : 0)
        guard record.listPosition != value else { return }
        record.listPosition = value
        changed()
    }

    func openExplanation(cardID id: UUID) {
        guard !busy, let card = record.cards[id], card.source.page.bookID == book?.id else { return }
        controller?.selection.cancel()
        focus(on: id, reveal: cardReveal?.id == id)
        activeCardID = id
        showsSidebar = true
        syncPreferences()
        let chat = card.conversation
        if !readOnly, chat.messages.isEmpty, chat.pendingID == nil, !chat.failed {
            startReply(for: id, question: nil)
        } else { changed(immediate: true) }
    }

    func closeConversation() {
        if tools.activity == .editing { tools.activity = .idle }
        activeCardID = nil
        controller?.captureState()
        syncPreferences()
        if !readOnly { changed(immediate: true) }
    }

    func setDraft(_ text: String, cardID id: UUID) {
        guard !readOnly, !busy, activeCardID == id, record.cards[id]?.conversation.draft != text else { return }
        record.cards.update(id) { $0.conversation.draft = text }
        changed()
    }

    func sendFollowUp(cardID id: UUID) {
        guard !readOnly, !busy, id == activeCardID, let chat = record.cards[id]?.conversation,
              chat.pendingID == nil, !chat.failed else { return }
        let question = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        record.cards.update(id) {
            let quote = $0.source.text?.quote
            $0.conversation.append(.reader, text: question, quote: quote)
            $0.conversation.draft = ""
        }
        startReply(for: id, question: question)
    }

    func retryExplanation(cardID id: UUID) {
        guard id == activeCardID, !busy, !readOnly, let chat = record.cards[id]?.conversation,
              chat.pendingID == nil, chat.failed else { return }
        let last = chat.messages.last
        startReply(for: id, question: last?.role == .reader ? last?.text : nil, quote: chat.pendingQuote)
    }

    private func startReply(for id: UUID, question: String?, quote: String? = nil) {
        guard let card = record.cards[id], let book, card.source.page.bookID == book.id,
              card.conversation.pendingID == nil else { return }
        let request = ExplanationRequest(bookID: book.id, cardID: id, requestID: UUID(),
                                         quote: quote ?? card.source.text?.quote ?? "", question: question)
        record.cards.update(id) {
            $0.conversation.pendingID = request.requestID
            $0.conversation.pendingQuote = request.quote
            $0.conversation.failed = false
        }
        changed(immediate: true)
        Task { [weak self, explanation] in
            let reply = try? await explanation.reply(to: request)
            self?.receive(request, reply: reply)
        }
    }

    func receive(_ request: ExplanationRequest, reply: String?) {
        guard !readOnly, request.bookID == book?.id, let card = record.cards[request.cardID],
              card.source.page.bookID == book?.id, card.conversation.pendingID == request.requestID else { return }
        record.cards.update(request.cardID) {
            $0.conversation.pendingID = nil
            if let reply {
                $0.conversation.append(.assistant, text: reply, quote: request.quote)
                $0.conversation.pendingQuote = nil
            } else { $0.conversation.failed = true }
        }
        controller?.refreshTools()
        changed(immediate: true)
    }
}
#endif
