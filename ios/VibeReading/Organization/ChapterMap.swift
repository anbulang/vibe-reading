import Foundation

/// 全章脑图与大纲共用的只读投影。小节和卡片按原书顺序，显示归属单独记录。
struct ChapterMap: Sendable {
    typealias GroupID = ChapterMapEdits.GroupID
    typealias SectionKey = ChapterMapEdits.SectionKey
    typealias Node = ChapterMapEdits.Node

    struct Section: Identifiable, Sendable {
        let source: ChapterOutline.Source
        let parentID: String?
        let title: String
        var expanded: Bool
        var cardCount = 0
        var id: String { source.id }
        var key: SectionKey { .init(source: source) }
        var defaultGroup: GroupID { .init(section: key, kind: .section) }
    }

    struct Group: Identifiable, Sendable {
        let id: GroupID
        let title: String
        var expanded: Bool
        let cardIDs: [UUID]
        let retained: Bool
        let hasPersonalTitle: Bool
        let canRemove: Bool
        var canvasTitle: String { id.kind == .section && !hasPersonalTitle ? "我的卡片" : title }
        var isAITopic: Bool {
            if case .ai = id.kind { return true }
            return false
        }
    }

    struct Card: Identifiable, Sendable {
        let section: SectionKey
        var sectionID: String { section.source.id }
        var groupingNeedsReview: Bool { entry.needsReview || section.source.needsReview }
        let entry: ChapterMaterials.Card
        let original: ReadingCard
        var groupID: GroupID
        var manuallyGrouped = false
        var id: UUID { original.id }
        var source: CardSource { original.source }
    }

    struct Summary: Identifiable, Sendable {
        let id: GroupID
        let original: OrganizationItem
        let decision: ChapterMapEdits.SummaryEdit.Decision?
        let needsReview: Bool
        let canDecide: Bool
        var text: String? {
            switch decision {
            case .rejected: nil
            case .revised(let text): text
            case nil: original.summary
            }
        }
    }

    struct Relation: Identifiable, Sendable {
        enum Origin: Sendable { case suggested, accepted, manual }
        let id: OrganizationRelation.Key
        let from, to: UUID
        let origin: Origin
        let suggestion: OrganizationRelation?
        let needsReview: Bool
        var kind: OrganizationRelation.Kind { id.kind }
    }

    let title: String
    let previous, canEdit, current, enhanced, partial: Bool
    let editableEdition: Bool
    private(set) var sections: [Section] = []
    private(set) var groups: [Group] = []
    private(set) var cards: [Card] = []
    private(set) var suggestions: [OrganizationItem] = []
    private(set) var summaries: [Summary] = []
    private(set) var relations: [Relation] = []
    private(set) var offsets: [Node: CGSize] = [:]
    private var savedSections = Set<SectionKey>()

    func canAdjustSection(_ key: SectionKey) -> Bool { canEdit && savedSections.contains(key) }

    private var index: [UUID: Int] = [:]

    subscript(id: UUID) -> Card? { index[id].map { cards[$0] } }

    init(review: OrganizationReview, sections input: [ChapterMaterials.Section], cards originals: ChapterCards,
         edits: ChapterMapEdits, supplements: Bool, current: Bool, writable: Bool = true) {
        title = review.edition?.materials.chapter ?? ""
        previous = review.previous
        editableEdition = review.canEdit
        canEdit = writable && editableEdition
        self.current = current && editableEdition
        enhanced = review.edition?.enhanced == true
        partial = review.edition?.partial == true
        guard let edition = review.edition,
              edition.materials.bookID == review.book.id, review.pages == edition.materials.pages else { return }

        let saved = edition.materials
        savedSections = Set(saved.sections.map { SectionKey(source: $0.source) })
        let live = review.usesLiveCards
        var active = live ? edits : .init()
        // 改名后尚未重整，预览只更新显示中的引用。旧版和只读预览都不回写存档。
        if live, let chapter = review.chapter, !chapter.needsReview {
            active.followChapterRename(from: saved, to: chapter.title, sections: input)
        }
        let byID = Dictionary(originals.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let entries = live ? input : Self.historical(input, in: saved, originals: byID)
        var ancestors: [Int] = []
        var positions: [String: Int] = [:]
        var expansion: [String: Bool] = [:]
        for section in entries where positions[section.id] == nil {
            let source = section.source
            while let last = ancestors.last, sections[last].source.depth >= source.depth {
                ancestors.removeLast()
            }
            let adjustment = review.previous ? nil : review.archive.adjustment(for: section, in: saved)
            let branch = Section(source: source, parentID: ancestors.last.map { sections[$0].id },
                                 title: adjustment?.title ?? source.title, expanded: false)
            expansion[section.id] = adjustment?.expanded
            positions[section.id] = sections.count
            if source.depth > 0 { ancestors.append(sections.count) }
            sections.append(branch)
            for entry in section.cards where index[entry.id] == nil {
                guard let original = byID[entry.id],
                      let card = Card(original, entry: entry, branch: branch, materials: saved,
                                      historical: !live) else { continue }
                index[entry.id] = cards.count
                cards.append(card)
            }
        }
        let items = review.visibleItems(cards: originals, supplements: supplements).filter { $0.references(saved) }
        suggestions = items.filter { $0.kind == .supplement }
        summaries = projectSummaries(items, edition: edition, edits: active)
        relations = projectRelations(edition, edits: active)
        arrange(active, positions: positions)
        for i in sections.indices.reversed() {
            let branch = sections[i]
            sections[i].expanded = expansion[branch.id] ?? (branch.cardCount > 0)
            if let parent = branch.parentID.flatMap({ positions[$0] }) {
                sections[parent].cardCount += branch.cardCount
            }
        }
        offsets = active.offsets.filter { $0.value.width.isFinite && $0.value.height.isFinite }
    }

    // 旧版只读。交集同时排除本次新增的卡和预览时已经失效的消息、附件。
    private static func historical(_ input: [ChapterMaterials.Section], in saved: ChapterMaterials,
                                   originals: [UUID: ReadingCard]) -> [ChapterMaterials.Section] {
        let live = Dictionary(input.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return saved.sections.map { section in
            guard let shown = live[section.id], section.source == shown.source else { return .init(source: section.source) }
            let entries = Dictionary(shown.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let cards = section.cards.compactMap { entry -> ChapterMaterials.Card? in
                guard let visible = entries[entry.id], let original = originals[entry.id],
                      entry.matchesInkSource(of: original) else { return nil }
                let messages = Set(visible.messages.map(\.id))
                let attachments = Set(visible.attachmentIDs)
                return .init(id: entry.id, needsReview: true,
                             attachmentIDs: entry.attachmentIDs.filter(attachments.contains),
                             messages: entry.messages.filter { messages.contains($0.id) })
            }
            return .init(source: section.source, cards: cards)
        }
    }

    // 按原卡位置和实际引用排列主题。同卡依次核对选段、备注、各份手写和各条消息。
    // 只排序自动归组的候选，不改变读者查看提炼的顺序，也不生成手动归属。
    private func citationOrder(_ item: OrganizationItem) -> [(Int, Int, Int)] {
        var order: [(Int, Int, Int)] = []
        let messages = Set(item.messageIDs)
        for i in item.cardIDs.compactMap({ index[$0] }).sorted() {
            let card = cards[i]
            if let anchor = card.source.text, item.anchors.contains(anchor) { order.append((i, 0, 0)) }
            if let sources = item.personalSources {
                if sources.contains(.note(cardID: card.id)) { order.append((i, 1, 0)) }
                for (j, id) in card.entry.attachmentIDs.enumerated()
                where sources.contains(.ink(cardID: card.id, attachmentID: id)) {
                    order.append((i, 2, j))
                }
            }
            for (j, message) in card.entry.messages.enumerated() where messages.contains(message.id) {
                order.append((i, 3, j))
            }
        }
        return order
    }

    private mutating func arrange(_ edits: ChapterMapEdits, positions: [String: Int]) {
        var titles: [GroupID: String] = [:]
        var order: [GroupID] = []
        var automatic: [UUID: GroupID] = [:]
        for section in sections {
            order.append(section.defaultGroup)
            titles[section.defaultGroup] = section.title
        }
        let topics = summaries.filter { !$0.needsReview && $0.text != nil }
            .map { ($0, citationOrder($0.original)) }
            .sorted { $0.1.lexicographicallyPrecedes($1.1, by: <) }
        for (summary, _) in topics {
            order.append(summary.id)
            titles[summary.id] = summary.original.title
            for id in summary.original.cardIDs where automatic[id] == nil { automatic[id] = summary.id }
        }
        // 人工保留的主题即使不再有有效摘要，仍保留标题和显式移入的卡，不自动套用旧提炼。
        var retained = Set<GroupID>()
        let themes: [(String, GroupID, String)] = edits.groups.compactMap { id, adjustment in
            guard titles[id] == nil, let title = adjustment.title,
                  let i = positions[id.section.source.id], sections[i].key == id.section else { return nil }
            switch id.kind {
            case .section: return nil
            case .theme(let uuid): return (uuid.uuidString, id, title)
            case .ai(let evidence):
                guard !id.section.source.needsReview else { return nil }
                retained.insert(id)
                return (evidence.cards.map(\.uuidString).sorted().joined(), id, title)
            }
        }
        for (_, id, title) in themes.sorted(by: { ($0.2, $0.0) < ($1.2, $1.0) }) {
            order.append(id)
            titles[id] = title
        }

        var members: [GroupID: [UUID]] = [:]
        for i in cards.indices {
            let card = cards[i]
            let target: GroupID
            if let manual = edits.assignments[card.id] {
                cards[i].manuallyGrouped = true
                target = titles[manual] == nil ? card.groupID : manual
            } else {
                target = automatic[card.id] ?? card.groupID
            }
            cards[i].groupID = target
            members[target, default: []].append(card.id)
            if let position = positions[target.section.source.id] { sections[position].cardCount += 1 }
        }
        // 删卡后撤销仍会用到历史归属。只有已显式移走全部成员的个人主题可移除。
        let assigned = Set(edits.assignments.values)
        groups = order.compactMap { id in
            let adjustment = edits.groups[id]
            guard let title = adjustment?.title ?? titles[id] else { return nil }
            if members[id] == nil && adjustment == nil { return nil }
            let personal: Bool
            var removable = false
            switch id.kind {
            case .theme:
                personal = true
                removable = canEdit && members[id] == nil && !assigned.contains(id)
            case .section: personal = adjustment?.title != nil
            case .ai: personal = adjustment?.renamed == true
            }
            return Group(id: id, title: title, expanded: adjustment?.expanded ?? true,
                         cardIDs: members[id] ?? [], retained: retained.contains(id),
                         hasPersonalTitle: personal, canRemove: removable)
        }
    }
}

private extension ChapterMap.Card {
    init?(_ live: ReadingCard, entry: ChapterMaterials.Card, branch: ChapterMap.Section,
          materials: ChapterMaterials, historical: Bool) {
        let page = live.source.page
        guard page.bookID == materials.bookID, materials.pages.contains(page.index),
              branch.source.pages.contains(page.index),
              live.source.text.map(branch.source.contains) != false || branch.source.needsReview else { return nil }
        var original = live
        let allowed = Set(entry.attachmentIDs)
        original.attachments = live.attachments.filter {
            allowed.contains($0.id) && $0.valid && $0.page.bookID == page.bookID && materials.pages.contains($0.page.index)
        }
        // 手写原卡依赖第一份副本定位。替换后不能拿新副本冒充旧版。
        if live.source.text == nil {
            guard let copy = original.attachments.first, copy.id == entry.attachmentIDs.first,
                  copy.id == live.attachments.first?.id, copy.page == page, copy.region == live.source.region else { return nil }
        }

        let history = Dictionary(grouping: live.conversation.messages, by: \.id)
        var messages = [CardConversation.Message]()
        let verified = entry.messages.filter { ref in
            guard let matches = history[ref.id], matches.count == 1, let message = matches.first,
                  !message.text.libraryNameKey.isEmpty,
                  ref.kind == .question ? message.role == .reader : message.isExplanation else { return false }
            messages.append(message)
            return true
        }
        original.chat = messages.isEmpty ? nil : CardConversation(messages: messages)
        let filtered = ChapterMaterials.Card(id: entry.id, needsReview: historical || entry.needsReview,
                                             attachmentIDs: original.attachments.map(\.id), messages: verified)
        self.init(section: branch.key, entry: filtered, original: original, groupID: branch.defaultGroup)
    }
}

extension ChapterMap {
    /// 只读或尚未纳入存档的小节仅在预览中开合。
    func previewing(_ expansion: [Node: Bool]) -> Self {
        guard !expansion.isEmpty else { return self }
        var copy = self
        for i in sections.indices where !canAdjustSection(sections[i].key) {
            if let expanded = expansion[.section(sections[i].key)] { copy.sections[i].expanded = expanded }
        }
        guard !canEdit else { return copy }
        for i in groups.indices {
            if let expanded = expansion[.group(groups[i].id)] { copy.groups[i].expanded = expanded }
        }
        return copy
    }
}
