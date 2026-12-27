import Foundation

enum HighlightColor: String, Codable, CaseIterable { case yellow, green, pink, blue, aurora }
enum CardAction { case mark(HighlightColor), explain }

/// 会话可能只有草稿或占位回复，不能用是否已有有效解释来决定入口。
struct CardMenuState: Equatable {
    let hasDetails: Bool
    let hasConversation: Bool
    let hasExplanation: Bool
    let highlight: HighlightColor?

    init(_ card: ReadingCard? = nil) {
        hasDetails = card?.hasDetails == true
        hasConversation = card?.chat != nil
        hasExplanation = card?.hasExplanation == true
        highlight = card?.displayHighlight
    }

    var conversationTitle: String { hasConversation ? "继续对话" : "解释" }
    var unmarkTitle: String { hasDetails ? "仅去掉高亮" : "取消标记" }
    var deleteTitle: String { highlight != nil && !hasDetails ? "删除标记" : "删除整卡" }
}

enum CardSource: Codable, Equatable, Sendable {
    case text(TextAnchor)
    case ink(PageKey, CGRect)

    var text: TextAnchor? {
        if case .text(let anchor) = self { return anchor }
        return nil
    }

    var page: PageKey {
        switch self {
        case .text(let anchor): anchor.page
        case .ink(let key, _): key
        }
    }

    var region: CGRect {
        switch self {
        case .text(let anchor): anchor.region
        case .ink(_, let box): box
        }
    }

    var title: String { text?.quote ?? "手写笔记" }
}

struct ReadingCard: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var source: CardSource
    var customTitle: String?
    var note: String?
    // 收录的 AI 内容和被引用的原文一同保留。用户改标题、备注或选段不会把它变成读者原话。
    var acceptedSupplement: OrganizationItem?
    var highlight: HighlightColor?
    var chat: CardConversation?
    var hasDetails: Bool {
        customTitle != nil || note != nil || acceptedSupplement != nil || chat != nil || !attachments.isEmpty
    }
    var menuState: CardMenuState { CardMenuState(self) }
    var canRemoveAttachment: Bool { source.text != nil || attachments.count > 1 }
    // 旧记录未保存偏好，直接解释的卡片也可能没有基础颜色。
    enum HighlightPreference: String, Codable, Sendable { case manual, removed }
    var highlightPreference: HighlightPreference?
    var hasExplanation: Bool {
        chat?.messages.contains(where: \.isExplanation) == true
    }
    var displayHighlight: HighlightColor? {
        guard highlightPreference != .removed else { return nil }
        if source.text != nil, highlightPreference != .manual,
           highlight == nil || highlight == .yellow, hasExplanation { return .aurora }
        return highlight
    }

    static func cleanedField(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    mutating func mark(_ color: HighlightColor) {
        highlight = color
        if highlightPreference == .removed { highlightPreference = nil }
    }

    var inkCopies: [InkAttachment]?
    var attachments: [InkAttachment] {
        get { inkCopies ?? [] }
        set { inkCopies = newValue }
    }
    var conversation: CardConversation {
        get { chat ?? CardConversation() }
        set { chat = newValue }
    }
}

struct ChapterCards: Codable, Equatable, Sendable {
    private(set) var items: [ReadingCard] = []

    var valid: Bool {
        let keys = items.compactMap { $0.source.text?.key }
        return Set(items.map(\.id)).count == items.count && keys.count == Set(keys).count
            && items.allSatisfy { card in
                let attachments = card.attachments
                guard Set(attachments.map(\.id)).count == attachments.count,
                      attachments.allSatisfy({ $0.valid && $0.page.bookID == card.source.page.bookID }) else { return false }
                switch card.source {
                case .text(let anchor): return anchor.valid
                case .ink(let page, let box): return attachments.first?.page == page && attachments.first?.region == box
                }
            }
    }

    subscript(id: UUID) -> ReadingCard? { items.first { $0.id == id } }

    mutating func update(_ id: UUID, _ edit: (inout ReadingCard) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        edit(&items[index])
    }

    mutating func recoverInterruptedRequests(retaining active: [ExplanationRequest] = []) {
        for index in items.indices {
            let card = items[index]
            guard let id = card.conversation.pendingID, !active.contains(where: {
                $0.bookID == card.source.page.bookID && $0.cardID == card.id && $0.requestID == id
            }) else { continue }
            items[index].conversation.interrupt()
        }
    }

    mutating func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    mutating func removeHighlight(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].source.text != nil, items[index].displayHighlight != nil else { return }
        if !items[index].hasDetails {
            items.remove(at: index)
        } else {
            items[index].highlight = nil
            items[index].highlightPreference = .removed
        }
    }

    mutating func upsert(_ anchor: TextAnchor, action: CardAction, refining id: UUID? = nil) -> UUID {
        // 只移动本次选文刚建的纯标记。拖柄碰到已有选段时沿用原卡及其颜色。
        if case .mark(let color) = action, let id, let index = items.firstIndex(where: { $0.id == id }),
           let old = items[index].source.text, old.page == anchor.page, old.key != anchor.key,
           items[index].highlight != nil, !items[index].hasDetails {
            if let target = items.first(where: { $0.source.text?.key == anchor.key }) {
                items.remove(at: index)
                if target.displayHighlight == nil { update(target.id) { $0.mark(color) } }
                return target.id
            }
            items[index].source = .text(anchor)
            items[index].mark(color)
            sort()
            return id
        }
        if let index = items.firstIndex(where: { $0.source.text?.key == anchor.key }) {
            if case .mark(let color) = action { items[index].mark(color) }
            return items[index].id
        }
        var card = ReadingCard(id: UUID(), source: .text(anchor))
        if case .mark(let color) = action { card.mark(color) }
        insert(card)
        return card.id
    }

    mutating func insert(_ card: ReadingCard) {
        items.append(card)
        sort()
    }

    mutating func sort() {
        items.sort { lhs, rhs in
            let a = lhs.source, b = rhs.source
            if a.page.index != b.page.index { return a.page.index < b.page.index }
            if a.region.maxY != b.region.maxY { return a.region.maxY > b.region.maxY }
            if a.region.minX != b.region.minX { return a.region.minX < b.region.minX }
            let i = a.text?.ranges.first?.location ?? 0
            let j = b.text?.ranges.first?.location ?? 0
            return i == j ? lhs.id.uuidString < rhs.id.uuidString : i < j
        }
    }
}
