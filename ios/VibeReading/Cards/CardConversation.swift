import Foundation

enum Sidebar: Equatable { case cards, conversation(UUID) }
struct CardListPosition: Codable, Sendable, Equatable {
    let top: UUID
    let offset: CGFloat
    // 早期原型保存的是列表绝对距离。缺少该标记时仅按卡片 ID 找回。
    var relativeToCard: Bool? = true
}
struct CardConversation: Codable, Equatable, Sendable {
    struct Message: Identifiable, Codable, Equatable, Sendable {
        enum Role: String, Codable { case reader, assistant }
        var id = UUID()
        let role: Role
        let text: String
    }
    var messages: [Message] = []
    var draft = ""
    var pendingID: UUID?
    var failed = false
}


extension ReaderSession {
    var sidebar: Sidebar { activeCardID.map(Sidebar.conversation) ?? .cards }

    func rememberList(top: UUID, offset: CGFloat) {
        guard activeCardID == nil, !readOnly, !busy, offset.isFinite, record.cards[top] != nil else { return }
        let value = CardListPosition(top: top, offset: max(0, offset))
        guard record.listPosition != value else { return }
        record.listPosition = value
        changed()
    }

    func openExplanation(cardID id: UUID) {
        guard !busy, let card = record.cards[id], card.source.page.bookID == book?.id else { return }
        controller?.selection.cancel()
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
            $0.conversation.messages.append(.init(role: .reader, text: question))
            $0.conversation.draft = ""
        }
        startReply(for: id, question: question)
    }

    func retryExplanation(cardID id: UUID) {
        guard id == activeCardID, !busy, !readOnly, let chat = record.cards[id]?.conversation,
              chat.pendingID == nil, chat.failed else { return }
        let last = chat.messages.last
        startReply(for: id, question: last?.role == .reader ? last?.text : nil)
    }

    private func startReply(for id: UUID, question: String?) {
        guard let card = record.cards[id], let book, card.source.page.bookID == book.id,
              card.conversation.pendingID == nil else { return }
        let request = ExplanationRequest(bookID: book.id, cardID: id, requestID: UUID(),
                                         quote: card.source.text?.quote ?? "", question: question)
        record.cards.update(id) {
            $0.conversation.pendingID = request.requestID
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
            if let reply { $0.conversation.messages.append(.init(role: .assistant, text: reply)) }
            else { $0.conversation.failed = true }
        }
        controller?.refreshTools()
        changed(immediate: true)
    }
}
