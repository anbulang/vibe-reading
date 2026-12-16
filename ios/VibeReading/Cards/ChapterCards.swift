import Foundation

enum HighlightColor: String, Codable, CaseIterable { case yellow, green, pink, blue }
enum CardAction { case mark(HighlightColor), explain }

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
    var highlight: HighlightColor?
    var chat: CardConversation?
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

    mutating func recoverInterruptedRequests() {
        for index in items.indices where items[index].conversation.pendingID != nil {
            items[index].conversation.pendingID = nil
            items[index].conversation.failed = true
        }
    }

    mutating func upsert(_ anchor: TextAnchor, action: CardAction) -> UUID {
        if let index = items.firstIndex(where: { $0.source.text?.key == anchor.key }) {
            if case .mark(let color) = action { items[index].highlight = color }
            return items[index].id
        }
        var card = ReadingCard(id: UUID(), source: .text(anchor))
        if case .mark(let color) = action { card.highlight = color }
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
