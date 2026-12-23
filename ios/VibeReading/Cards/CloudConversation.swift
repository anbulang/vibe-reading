import Foundation

/// 只保存核对与回看所需的来源，不保存整章文本。相同引文的另一处也属于不同来源。
struct CloudSource: Codable, Equatable, Sendable {
    let anchor: TextAnchor
    let chapterRevision: UUID?
    let pages: Range<Int>?
    let chapter: String?
    let needsReview: Bool

    init(book: Book, anchor: TextAnchor) {
        self.anchor = anchor
        chapterRevision = book.chapterRevision
        let section = book.chapter(containing: anchor.page.index)
        pages = section?.pages
        chapter = section?.title
        needsReview = book.chapterLoadFailed || section?.needsReview != false
    }
}

struct CloudOrigin: Codable, Equatable, Sendable {
    let source: CloudSource
    let service: CloudService
}

struct CloudPrompt: Codable, Equatable, Sendable {
    let origin: CloudOrigin
    // 问题只写入一个读者气泡。初次解释没有对应的读者气泡。
    let readerID: UUID?
    let selectionOnly: Bool
}

enum CloudAction: Equatable { case explain, draft, retry }

extension ReadingCard {
    enum ConversationMode { case local, choose, cloud, closed, newService }

    @MainActor
    func conversationMode(_ settings: CloudSettings) -> ConversationMode {
        let chat = conversation
        guard let cloud = chat.cloud else {
            if source.text == nil || !chat.messages.isEmpty || chat.pendingID != nil || chat.failed { return .local }
            return settings.localOnly ? .local : .choose
        }
        guard cloud.origin.service.root == settings.root else { return .newService }
        return settings.authorization == nil ? .closed : .cloud
    }
}

enum ConversationFailure: Error, Codable, Equatable, Sendable, LocalizedError {
    case service(CloudError), sourceChanged, selectionTooLong, interrupted

    var errorDescription: String? {
        switch self {
        case .service(let error): error.message
        case .sourceChanged: "选段或章节已变化，请核对原文后重新解释。"
        case .selectionTooLong: "选段超过 3000 字，请缩短后重新解释。"
        case .interrupted: "上次解释已中断，可手动重试。"
        }
    }
}

struct ConversationReply: Sendable {
    enum Result: Sendable {
        case local(String?), answer(CloudAnswer), failure(ConversationFailure)
    }

    let request: ExplanationRequest
    let result: Result
}

struct ConversationCitation: Identifiable {
    let anchor: TextAnchor
    let title: String
    // 返回的引用可能只有第 2 段或顺序已变，显示顺序只用于区分操作控件。
    let position: Int?
    var id: TextKey { anchor.key }
}

extension CardConversation.Message {
    var citations: [ConversationCitation] {
        guard let cloud, let sources, isExplanation else { return [] }
        return sources.enumerated().map { index, anchor in
            let title = anchor == cloud.origin.source.anchor ? "选段" : "原文"
            return ConversationCitation(anchor: anchor, title: title, position: index + 1)
        }
    }

    var isExplanation: Bool {
        guard role == .assistant else { return false }
        guard let cloud else {
            return text != CloudAnswer.insufficient.text && LocalExplanation.providesContent(text)
        }
        guard let sources, !sources.isEmpty, CloudChat.hasExplanation(text) else { return false }
        let source = cloud.origin.source
        return sources.allSatisfy {
            $0.valid && !$0.needsReview && $0.page.bookID == source.anchor.page.bookID &&
                ($0 == source.anchor || (!cloud.selectionOnly && !source.needsReview && source.pages?.contains($0.page.index) == true))
        }
    }
}

extension CardConversation {
    mutating func setDraft(_ text: String, authorized origin: CloudOrigin?) {
        // 修改一部分旧草稿不等于同意转发。只有清空后重新输入才绑定当前接收方。
        if draft.isEmpty { draftOrigin = origin }
        if text.isEmpty || draftOrigin != origin { draftOrigin = nil }
        draft = text
    }

    func needsDraftConfirmation(for origin: CloudOrigin) -> Bool {
        !draft.isEmpty && draftOrigin != origin
    }

    func cloudHistory(for origin: CloudOrigin) -> [CloudTurn] {
        var history = [CloudTurn]()
        for index in messages.indices.reversed() {
            let answer = messages[index]
            guard let prompt = answer.cloud, prompt.origin == origin, answer.isExplanation else { continue }
            var question: String?
            if let id = prompt.readerID {
                guard index > 0 else { continue }
                let reader = messages[index - 1]
                guard reader.id == id, reader.role == .reader, reader.cloud == prompt else { continue }
                question = reader.text
            }
            history.append(.init(question: question, answer: answer.text))
            if history.count == 6 { break }
        }
        return history.reversed()
    }

    mutating func startCloud(cardID: UUID, origin: CloudOrigin, action: CloudAction) -> ExplanationRequest? {
        let anchor = origin.source.anchor
        guard pendingID == nil, anchor.valid, !anchor.needsReview else { return nil }
        let question: String?
        var selectionOnly = false
        switch action {
        case .explain:
            question = nil
        case .draft:
            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !failed, !text.libraryNameKey.isEmpty else { return nil }
            question = text
            append(.reader, text: text, quote: anchor.quote)
            setDraft("", authorized: nil)
        case .retry:
            guard failed, let cloud, cloud.origin.service.root == origin.service.root,
                  cloud.origin.source == origin.source else { return nil }
            if let id = cloud.readerID {
                guard let last = messages.last, last.id == id, last.role == .reader, last.cloud == cloud else { return nil }
                question = last.text
            } else { question = nil }
            selectionOnly = cloud.selectionOnly || cloud.origin.service != origin.service
        }
        let prompt = CloudPrompt(origin: origin, readerID: question == nil ? nil : messages.last?.id,
                                 selectionOnly: selectionOnly)
        if question != nil { messages[messages.count - 1].cloud = prompt }
        cloud = prompt
        failed = false
        cloudFailure = nil
        let id = UUID()
        pendingID = id
        pendingQuote = anchor.quote
        return ExplanationRequest(bookID: anchor.page.bookID, cardID: cardID, requestID: id,
                                  quote: anchor.quote, question: question)
    }

    mutating func interrupt(_ reason: ConversationFailure = .interrupted) {
        pendingID = nil
        failed = true
        if cloud != nil { cloudFailure = reason }
    }

    mutating func abandonRetry() {
        guard failed, pendingID == nil else { return }
        failed = false
        cloudFailure = nil
        pendingQuote = nil
    }
}

extension ChapterCards {
    /// 当前书和离书回写共用同一接收条件。卡片改选后仍按发起时的位置保存引文。
    @discardableResult
    mutating func receive(_ reply: ConversationReply) -> Bool {
        let request = reply.request
        guard let card = self[request.cardID], card.source.page.bookID == request.bookID,
              card.conversation.pendingID == request.requestID else { return false }
        var chat = card.conversation
        switch (chat.cloud, reply.result) {
        case (nil, .local(let text)):
            if let text { chat.append(.assistant, text: text, quote: request.quote) }
            else { chat.interrupt() }
        case (.some, .failure(let failure)):
            chat.interrupt(failure)
        case (let prompt?, .answer(let answer)):
            let quote = prompt.origin.source.anchor.quote
            guard prompt.origin.source.anchor.page.bookID == request.bookID, quote == request.quote else { return false }
            chat.append(.assistant, text: answer.text, quote: quote)
            let index = chat.messages.count - 1
            chat.messages[index].cloud = prompt
            switch answer {
            case .insufficient: chat.messages[index].sources = []
            case .explanation(_, let sources):
                chat.messages[index].sources = sources
                if !chat.messages[index].isExplanation {
                    chat.messages.removeLast()
                    chat.interrupt(.service(.invalidResponse))
                }
            }
        default: return false
        }
        chat.pendingID = nil
        if !chat.failed { chat.pendingQuote = nil }
        update(request.cardID) { $0.conversation = chat }
        return true
    }
}
