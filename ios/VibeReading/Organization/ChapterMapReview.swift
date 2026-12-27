import Foundation

/// 大纲与详情按同一批原卡和提炼索引，不依赖画布折叠状态。
struct ChapterMapReview: Sendable {
    struct Branch: Identifiable, Sendable {
        let section: ChapterMap.Section
        let groups: [ChapterMap.Group]
        let summaries: [ChapterMap.Summary]
        let suggestions: [OrganizationItem]
        var id: String { section.id }
    }

    let map: ChapterMap
    let outline: [Branch]
    let summaries: [ChapterMap.Summary]
    let pageOrdinals: [UUID: Int]

    init(_ map: ChapterMap) {
        self.map = map
        let groups = Dictionary(grouping: map.groups, by: \.id.section)
        summaries = map.summaries.filter { $0.text != nil }
        let topics = Dictionary(grouping: summaries, by: \.id.section)
        let supplements = Dictionary(grouping: map.suggestions, by: \.sectionID)
        outline = map.sections.map {
            Branch(section: $0, groups: groups[$0.key] ?? [], summaries: topics[$0.key] ?? [],
                   suggestions: supplements[$0.id] ?? [])
        }
        var numbers: [UUID: Int] = [:]
        for cards in Dictionary(grouping: map.cards, by: \.source.page).values where cards.count > 1 {
            for (index, card) in cards.sorted(by: Self.precedes).enumerated() {
                numbers[card.id] = index + 1
            }
        }
        pageOrdinals = numbers
    }

    // 文本按页内起点，只有手写的卡按 PDF 坐标从上到下、从左到右。
    private static func precedes(_ a: ChapterMap.Card, _ b: ChapterMap.Card) -> Bool {
        func key(_ card: ChapterMap.Card) -> (Int, CGFloat, CGFloat, String) {
            let source = card.source
            return (source.text?.ranges.first?.location ?? .max, -source.region.maxY, source.region.minX,
                    card.id.uuidString)
        }
        return key(a) < key(b)
    }

    func position(_ card: ChapterMap.Card) -> String {
        let order = pageOrdinals[card.id].map { " · 本页第 \($0) 处" } ?? ""
        return "第 \(card.source.page.index + 1) 页\(order) · \(card.section.source.title)"
    }

    // 缩略卡整体朗读。普通卡只替换页码的朗读，保留其余内容。
    func cardHeaderLabel(_ card: ChapterMap.Card, level: ChapterMapPresentation) -> String {
        level.structureOnly ? "\(position(card)) · \(card.canvasTitle)" : position(card)
    }

    func relationLabel(_ link: ChapterMapLayout.Relation) -> String {
        func endpoint(_ id: UUID) -> String {
            guard let card = map[id] else { return "原卡待核对" }
            let title = card.original.customTitle ?? card.source.title
            return "\(position(card)) · \(title.prefix(48))"
        }
        return "\(link.origin.mapLabel) · \(link.kind.reading) · 甲，\(endpoint(link.from)) · 乙，\(endpoint(link.to))"
    }

    func relations(for id: UUID) -> [ChapterMap.Relation] {
        map.relations.filter { $0.from == id || $0.to == id }
    }

    func canConnect(_ kind: OrganizationRelation.Kind, from: UUID, to: UUID) -> Bool {
        let key = OrganizationRelation.Key(kind: kind, from: from, to: to)
        return map.canEdit && from != to && map[from] != nil && map[to] != nil
            && !map.relations.contains { $0.id == key }
    }
}

extension ChapterMap.Card {
    var canvasTitle: String {
        original.customTitle ?? original.acceptedSupplement?.title ?? source.title
    }

    struct Line: Identifiable {
        let message: ChapterMaterials.Message
        let text: String
        let number: Int
        let corrects: Int?
        let unanswered: Bool
        var id: UUID { message.id }
    }

    /// 只展示已收录的消息。核对引用时仍沿用完整问答中的序号和更正指向。
    func dialogue(citing item: OrganizationItem? = nil) -> [Line] {
        let numbers = Dictionary(entry.messages.enumerated().map { ($1.id, $0 + 1) },
                                 uniquingKeysWith: { first, _ in first })
        let unanswered = Set(entry.unansweredIDs)
        let cited = item.map { Set($0.messageIDs) }
        return zip(entry.messages, original.conversation.messages).compactMap { ref, message in
            guard ref.id == message.id, let number = numbers[ref.id], cited?.contains(ref.id) != false else { return nil }
            if let digests = item?.textDigests,
               digests[.message(cardID: id, messageID: ref.id)] != OrganizationItem.Citation.digest(message.text) {
                return nil
            }
            return Line(message: ref, text: message.text, number: number,
                        corrects: ref.correctionOf.flatMap { numbers[$0] }, unanswered: unanswered.contains(ref.id))
        }
    }
}

extension OrganizationRelation.Kind {
    var name: String {
        switch self {
        case .support: "支持"
        case .contrast: "对比"
        case .example: "举例"
        case .prerequisite: "前提"
        }
    }

    var reading: String {
        switch self {
        case .support: "甲支持乙"
        case .contrast: "甲与乙对比"
        case .example: "甲是乙的例子"
        case .prerequisite: "甲是乙的前提"
        }
    }
}

extension ChapterMap.Card {
    func personalEvidence(for item: OrganizationItem) -> (note: String?, copies: [InkAttachment]) {
        func matches(_ source: OrganizationItem.PersonalSource, text: String?) -> Bool {
            guard item.personalSources?.contains(source) == true else { return false }
            guard let digests = item.textDigests else { return true }
            // 临时识别文字可能不在原卡上。这时只展示同一份墨迹，不回填其他转写。
            guard let text else { return true }
            return digests[.personal(source)] == OrganizationItem.Citation.digest(text)
        }
        let note = matches(.note(cardID: id), text: original.note) ? original.note : nil
        let copies = original.attachments.filter {
            $0.inkOnly != true && matches(.ink(cardID: id, attachmentID: $0.id), text: $0.recognizedText)
        }
        return (note, copies)
    }
}

struct ChapterMapRequest: Hashable, Sendable {
    let generation: UUID
    let diagram: Bool
    let supplements: Bool
    let temporary: [ChapterMap.Node: Bool]

    /// 保持大纲的滚动位置和手写核对输入。等待期间整页禁用，不复用旧画布或已隐藏的补充。
    func canKeepOutline(whileLoading next: Self) -> Bool {
        !diagram && !next.diagram && supplements == next.supplements
    }
}
