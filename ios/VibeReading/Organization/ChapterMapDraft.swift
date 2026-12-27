import Foundation

/// 表单只带进入时的代号。收到新快照时保留输入，但不能借新快照提交旧操作。
struct ChapterMapDraft: Identifiable {
    enum Target {
        case title(ChapterMap.Node)
        case revision(ChapterMap.GroupID)
        case grouping(UUID)
        case connect(UUID)
    }

    enum Grouping: Equatable {
        case automatic, existing(ChapterMap.GroupID), newTheme
    }

    let id = UUID()
    let generation: UUID
    let target: Target
    let review: ChapterMapReview
    let initial: String
    var text: String
    var grouping: Grouping = .newTheme
    var destination: UUID?
    var kind = OrganizationRelation.Kind.support

    init(_ target: Target, map: ChapterMap, generation: UUID) {
        self.target = target
        self.generation = generation
        review = ChapterMapReview(map)
        switch target {
        case .title(.card(let id)): initial = map[id]?.original.customTitle ?? ""
        case .title(.section(let key)): initial = map.sections.first { $0.key == key }?.title ?? ""
        case .title(.group(let id)): initial = map.groups.first { $0.id == id }?.title ?? ""
        case .revision(let id): initial = map.summaries.first { $0.id == id }?.text ?? ""
        case .grouping, .connect: initial = ""
        }
        text = initial
    }

    var hidesCardByClearingTitle: Bool {
        guard case .title(.card(let id)) = target, let card = review.map[id],
              !initial.libraryNameKey.isEmpty, text.libraryNameKey.isEmpty else { return false }
        return !ChapterMaterials.hasContentBesidesTitle(card.original, attachments: card.entry.attachmentIDs,
                                                       messages: card.entry.messages)
    }

    func change(in display: OrganizationOutputState) -> ChapterMapChange? {
        let map = review.map
        guard display.canPersist(generation), display.snapshot?.editable == true, map.canEdit else { return nil }
        switch target {
        case .title(let node):
            guard initial != text else { return nil }
            switch node {
            case .section(let key): guard map.canAdjustSection(key) else { return nil }
            case .group: guard !text.libraryNameKey.isEmpty else { return nil }
            case .card(let id): guard map[id] != nil else { return nil }
            }
            return .title(node, text)
        case .revision(let id):
            guard !text.libraryNameKey.isEmpty, text != initial,
                  map.summaries.contains(where: { $0.id == id && $0.text != nil && $0.canDecide }) else { return nil }
            return .decide(id, .revised(text))
        case .grouping(let id):
            guard let card = map[id] else { return nil }
            switch grouping {
            case .automatic: return card.manuallyGrouped ? .restoreGrouping(id) : nil
            case .existing(let group): return group == card.groupID ? nil : .assign(id, to: group)
            case .newTheme:
                guard !text.libraryNameKey.isEmpty else { return nil }
                return .createTheme(card.groupID.section, title: text, card: id)
            }
        case .connect(let from):
            guard let destination, review.canConnect(kind, from: from, to: destination) else { return nil }
            return .connect(kind, from: from, to: destination)
        }
    }
}
