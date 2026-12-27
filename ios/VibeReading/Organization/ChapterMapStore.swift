import Foundation

enum ChapterMapChange: Sendable {
    case offset(ChapterMap.Node, CGSize)
    case resetPosition(ChapterMap.Node)
    case resetPositions
    case assign(UUID, to: ChapterMap.GroupID?)
    case restoreGrouping(UUID)
    case createTheme(ChapterMap.SectionKey, title: String, card: UUID)
    case removeTheme(ChapterMap.GroupID)
    case title(ChapterMap.Node, String)
    case expanded(ChapterMap.Node, Bool)
    case connect(OrganizationRelation.Kind, from: UUID, to: UUID)
    case accept(OrganizationRelation.Key)
    case remove(OrganizationRelation.Key)
    case decide(ChapterMap.GroupID, ChapterMapEdits.SummaryEdit.Decision)
}

extension OrganizationReview {
    var mapEdits: ChapterMapEdits {
        usesLiveCards ? record?.mapEdits ?? .init() : .init()
    }
}

extension BookLibrary {
    /// 从当前存档应用单次操作。读盘、复核、保存之间不挂起，也不覆盖并行完成的其他调整。
    func editMap(_ change: ChapterMapChange, in shown: OrganizationReview, cards: ChapterCards,
                 sections: [ChapterMaterials.Section], current: Bool) throws {
        let latest = try checkedReview(shown)
        guard let edition = latest.edition, let chapter = latest.chapter, cards.valid else {
            throw OrganizationStoreError.outdated
        }
        let materials = edition.materials
        let outline = try ChapterOutline.read(book: latest.book, chapter: chapter)
        guard sections == ChapterMaterials.make(outline: outline, cards: cards).sections else {
            throw OrganizationStoreError.outdated
        }
        let map = ChapterMap(review: latest, sections: sections, cards: cards, edits: latest.mapEdits,
                             supplements: false, current: current)
        var disk = latest.archive
        switch change {
        case .title(.section(let id), _), .expanded(.section(let id), _):
            guard let source = materials.sections.first(where: { $0.source == id.source }),
                  map.sections.contains(where: { $0.key == id }) else { throw OrganizationStoreError.outdated }
            let old = shown.archive.adjustment(for: source, in: materials)
            var value = disk.adjustment(for: source, in: materials) ?? .init()
            if case .title(_, let text) = change {
                guard old?.title == value.title else { throw OrganizationStoreError.outdated }
                let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                value.title = title.isEmpty ? nil : title
            }
            if case .expanded(_, let expanded) = change {
                guard old?.expanded == value.expanded else { throw OrganizationStoreError.outdated }
                value.expanded = expanded
            }
            disk.adjust(value, section: source, in: materials)
        default:
            var edits = latest.mapEdits
            try edits.apply(change, to: map, shown: shown.mapEdits, edition: edition)
            try disk.setMapEdits(edits, for: latest.pages)
        }

        // 阅读存档只读。会话在提交前另查待存操作，这里拒绝已经被删改的原卡。
        let url = latest.book.url.deletingLastPathComponent().appending(path: "reader.json")
        let reader = try AtomicFiles.read(url, in: root).map { try JSONDecoder().decode(ReaderRecord.self, from: $0) }
        guard reader?.isValid != false, (reader?.cards ?? .init()) == cards else {
            throw OrganizationStoreError.outdated
        }
        try saveOrganization(disk, for: latest.book)
    }
}

private extension ChapterMapEdits {
    mutating func apply(_ change: ChapterMapChange, to map: ChapterMap, shown: Self,
                        edition: OrganizationArchive.Edition) throws {
        let conflict = OrganizationStoreError.outdated
        switch change {
        case .offset(let node, _), .resetPosition(let node):
            guard offsets[node] == shown.offsets[node] else { throw conflict }
            switch node {
            case .section(let key): guard map.sections.contains(where: { $0.key == key }) else { throw conflict }
            case .card(let id): guard map[id] != nil else { throw conflict }
            case .group(let id): try retain(id, in: map)
            }
            if case .offset(_, let value) = change {
                guard Self.validOffset(value) else { throw conflict }
                offsets[node] = value
            } else {
                offsets[node] = nil
            }
        case .resetPositions:
            guard offsets == shown.offsets else { throw conflict }
            offsets.removeAll()
        case .assign(let card, let target):
            guard let source = map[card], assignments[card] == shown.assignments[card] else { throw conflict }
            // nil 明确移回原节。即使本次或下次 AI 建议分组也保留读者选择。
            let group = target ?? GroupID(section: source.section, kind: .section)
            try retain(group, in: map)
            assignments[card] = group
        case .restoreGrouping(let card):
            guard map[card]?.manuallyGrouped == true, assignments[card] == shown.assignments[card]
            else { throw conflict }
            assignments[card] = nil
        case .createTheme(let key, let title, let card):
            guard map[card] != nil, assignments[card] == shown.assignments[card],
                  map.sections.contains(where: { $0.key == key }) else { throw conflict }
            let id = GroupID(section: key, kind: .theme(UUID()))
            groups[id] = .init(title: try checked(title))
            assignments[card] = id
        case .removeTheme(let id):
            guard map.groups.contains(where: { $0.id == id && $0.canRemove }),
                  !shown.assignments.values.contains(id), groups[id] == shown.groups[id],
                  offsets[.group(id)] == shown.offsets[.group(id)] else { throw conflict }
            groups[id] = nil
            offsets[.group(id)] = nil
        case .title(.group(let id), let title):
            // 首次移动或折叠会自动保留当时的 AI 标题，不能因此阻止同一页上的改名。
            let original = map.summaries.first(where: { $0.id == id })?.original.title
            guard (groups[id]?.title ?? original) == (shown.groups[id]?.title ?? original) else { throw conflict }
            try retain(id, in: map)
            groups[id, default: .init()].title = try checked(title)
            if case .ai = id.kind { groups[id]?.renamed = true }
        case .expanded(.group(let id), let expanded):
            guard groups[id]?.expanded == shown.groups[id]?.expanded else { throw conflict }
            try retain(id, in: map)
            groups[id, default: .init()].expanded = expanded
        case .title, .expanded:
            throw conflict
        case .connect(let kind, let from, let to):
            let key = OrganizationRelation.Key(kind: kind, from: from, to: to)
            guard from != to, map[from] != nil, map[to] != nil,
                  !map.relations.contains(where: { $0.id == key }) else { throw conflict }
            let removed = relations.first { $0.key == key }?.removedSuggestion
            try setRelation(.manual(kind, from: from, to: to, removed: removed), for: key, shown: shown)
        case .accept(let key), .remove(let key):
            guard let link = map.relations.first(where: { $0.id == key }) else { throw conflict }
            if case .accept = change {
                guard link.origin == .suggested, !link.needsReview, let suggestion = link.suggestion else { throw conflict }
                try setRelation(.accepted(suggestion), for: key, shown: shown)
            } else {
                // 优先恢复读者实际移除的建议。旧档和新建的个人线还可能遮住本次回包的建议。
                let removed = relations.first { $0.key == key }?.removedSuggestion
                try setRelation(nil, for: key, shown: shown)
                let suggestion = link.suggestion ?? removed ?? map.projectRelations(edition, edits: self)
                    .first(where: { $0.id == key })?.suggestion
                if let suggestion { relations.append(.removed(suggestion)) }
            }
        case .decide(let id, let decision):
            guard summaries[id] == shown.summaries[id],
                  let summary = map.summaries.first(where: { $0.id == id }), summary.canDecide else { throw conflict }
            let value: SummaryEdit.Decision
            switch decision {
            case .revised(let text): value = .revised(try checked(text))
            case .rejected: value = .rejected
            }
            summaries[id] = .init(original: summary.original, decision: value, version: edition.version)
        }
    }

    private func checked(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.libraryNameKey.isEmpty else { throw OrganizationStoreError.outdated }
        return value
    }

    private mutating func retain(_ id: GroupID, in map: ChapterMap) throws {
        // 空小节仍是有效归组目标。保留 AI 主题时只固定其标题，显式移入的卡跟随它。
        if case .section = id.kind, map.sections.contains(where: { $0.defaultGroup == id }) { return }
        guard let group = map.groups.first(where: { $0.id == id }) else { throw OrganizationStoreError.outdated }
        if case .ai = id.kind { groups[id, default: .init()].title = group.title }
    }

    private mutating func setRelation(_ value: RelationEdit?, for key: OrganizationRelation.Key, shown: Self) throws {
        guard relations.first(where: { $0.key == key }) == shown.relations.first(where: { $0.key == key })
        else { throw OrganizationStoreError.outdated }
        relations.removeAll { $0.key == key }
        if let value { relations.append(value) }
    }
}
