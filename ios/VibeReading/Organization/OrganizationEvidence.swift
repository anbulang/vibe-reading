import Foundation

/// 只有 Input 允许编码。卡、消息与原文锚点的映射只用于本机核对回包。
struct OrganizationEvidence: Sendable {
    struct Input: Encodable, Sendable {
        struct Source: Encodable, Sendable {
            let id: Int
            let section: Int
            let card: Int?
            let kind: String
            let text: String
            let replyTo: Int?
            let correctionOf: Int?
        }
        let title: String
        let author: String?
        let chapter: String?
        let supplements: Bool
        var sections: [Int: String] = [:]
        var sources: [Source] = []
    }

    struct Reference: Sendable {
        let sectionID: String
        let cardID: UUID?
        let messageID: UUID?
        let anchor: TextAnchor?
        let personal: OrganizationItem.PersonalSource?
    }

    let service: CloudService
    let materials: ChapterMaterials
    private(set) var input: Input
    private(set) var references: [Reference] = []
    private(set) var partial = false
    var supplements: Bool { input.supplements }

    static func make(outline: ChapterOutline, materials: ChapterMaterials, cards: ChapterCards,
                     supplements: Bool, service: CloudService) throws -> Self? {
        try Task.checkCancellation()
        guard outline.chapterVerified, cards.valid, materials == ChapterMaterials.make(outline: outline, cards: cards)
        else { return nil }
        let passages = try OrganizationPassages(outline, materials: materials, cards: cards, supplements: supplements)
        let input = Input(title: passages.title, author: passages.author, chapter: passages.chapter,
                          supplements: supplements)
        var result = Self(service: service, materials: materials, input: input)
        // 总预算含书目、小节标题及所有材料，按 UTF-16 计。单条不切片，重试不轮换材料。
        var remaining = 8_000 - input.title.utf16.count - (input.author?.utf16.count ?? 0) - (input.chapter?.utf16.count ?? 0)
        var cardNumber = 0
        func add(_ kind: String, _ raw: String, section index: Int, card: UUID? = nil, anchor: TextAnchor? = nil,
                 personal: OrganizationItem.PersonalSource? = nil,
                 message: ChapterMaterials.Message? = nil, prior: [UUID: Int] = [:]) -> Int? {
            let source = materials.sections[index].source
            let title = source.heading?.quote
            let heading = result.input.sections[index + 1] == nil ? title : nil
            let text = raw.libraryNameKey
            let cost = text.utf16.count + (heading?.utf16.count ?? 0)
            guard !text.isEmpty, text.utf16.count <= 800, result.references.count < 64,
                  cost <= remaining, passages.allows(text, anchor: anchor),
                  heading.map({ passages.allows($0) }) != false else {
                result.partial = true
                return nil
            }
            remaining -= cost
            let id = result.references.count + 1
            result.input.sections[index + 1] = title
            result.input.sources.append(.init(id: id, section: index + 1, card: card == nil ? nil : cardNumber,
                                              kind: kind, text: text, replyTo: message?.questionID.flatMap { prior[$0] },
                                              correctionOf: message?.correctionOf.flatMap { prior[$0] }))
            result.references.append(.init(sectionID: source.id, cardID: card, messageID: message?.id,
                                            anchor: anchor, personal: personal))
            return id
        }

        let originals = Dictionary(uniqueKeysWithValues: cards.items.map { ($0.id, $0) })
        for (index, section) in materials.sections.enumerated() {
            for item in section.cards {
                try Task.checkCancellation()
                guard !item.needsReview, let card = originals[item.id] else { result.partial = true; continue }
                cardNumber += 1
                let copies = card.attachments.compactMap { copy -> (UUID, String)? in
                    guard copy.inkOnly != true, item.attachmentIDs.contains(copy.id),
                          let text = copy.recognizedText else { return nil }
                    return (copy.id, text)
                }
                let history = card.conversation.messages
                guard Set(history.map(\.id)).count == history.count else { result.partial = true; continue }
                let messages = Dictionary(uniqueKeysWithValues: history.map { ($0.id, $0) })
                let verified = item.messages.filter {
                    !$0.needsReview && $0.kind != .example && messages[$0.id]?.cloud?.origin.service == service
                }
                if verified.count != item.messages.count || copies.count != item.attachmentIDs.count { result.partial = true }
                guard card.highlight != nil || card.note != nil || !copies.isEmpty || !verified.isEmpty else { continue }
                if let anchor = card.source.text {
                    _ = add("mark", anchor.quote, section: index, card: item.id, anchor: anchor)
                }
                if let note = card.note {
                    _ = add("note", note, section: index, card: item.id, personal: .note(cardID: item.id))
                }
                for (id, text) in copies {
                    _ = add("ink", text, section: index, card: item.id,
                            personal: .ink(cardID: item.id, attachmentID: id))
                }
                var sent: [UUID: Int] = [:]
                for message in verified {
                    guard let original = messages[message.id],
                          message.questionID.map({ sent[$0] != nil }) != false,
                          message.correctionOf.map({ sent[$0] != nil }) != false else {
                        result.partial = true
                        continue
                    }
                    sent[message.id] = add(message.kind.rawValue, original.text, section: index, card: item.id,
                                           message: message, prior: sent)
                }
            }
        }
        if supplements {
            for (index, section) in materials.sections.enumerated() {
                try Task.checkCancellation()
                switch passages.passage(for: section.source, in: outline) {
                case .none: continue
                case .unavailable: result.partial = true
                case .verified(let anchor): _ = add("passage", anchor.quote, section: index, anchor: anchor)
                }
            }
        }
        return result.references.isEmpty ? nil : result
    }
}
