import Foundation

/// 一份仅适用于指定书目与章范围的本机调整。不含原卡、聊天或墨迹。
struct ChapterMapEdits: Codable, Equatable, Sendable {
    /// 位置相同但范围、标题锚点或可信程度改变时，不沿用旧归组。
    struct SectionKey: Hashable, Codable, Sendable {
        let source: ChapterOutline.Source
        func hash(into hasher: inout Hasher) { hasher.combine(source.id) }
    }

    /// 服务可以改变标题、文案、引用顺序与随机 ID。核对决定跟随实际依据。
    struct Evidence: Hashable, Codable, Sendable {
        let cards: Set<UUID>
        let messages: Set<UUID>
        let anchors: [TextAnchor]
        let personalSources: Set<OrganizationItem.PersonalSource>?
        let textDigests: [OrganizationItem.Citation: Data]?
        let legacyID: UUID?

        init(_ item: OrganizationItem) {
            cards = Set(item.cardIDs)
            messages = Set(item.messageIDs)
            personalSources = item.personalSources
            textDigests = item.textDigests
            // 仅有卡号的旧提炼无法区分同卡上的不同个人材料，不跨条目迁移决定。
            legacyID = item.anchors.isEmpty && messages.isEmpty && personalSources == nil ? item.id : nil
            anchors = item.anchors.sorted {
                if $0.page.index != $1.page.index { return $0.page.index < $1.page.index }
                return $0.ranges.lexicographicallyPrecedes($1.ranges) {
                    ($0.location, $0.length) < ($1.location, $1.length)
                }
            }
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(cards)
            hasher.combine(messages)
            hasher.combine(personalSources)
            hasher.combine(textDigests)
            hasher.combine(legacyID)
        }
    }

    struct GroupID: Hashable, Codable, Sendable {
        enum Kind: Hashable, Codable, Sendable {
            case section, theme(UUID), ai(Evidence)
        }
        let section: SectionKey
        let kind: Kind
    }

    enum Node: Hashable, Codable, Sendable {
        case section(SectionKey), group(GroupID), card(UUID)
    }

    struct SummaryEdit: Codable, Equatable, Sendable {
        enum Decision: Codable, Equatable, Sendable {
            case revised(String), rejected
        }
        let original: OrganizationItem
        let decision: Decision
        // 保留作决定时的版次，跨版匹配只核对实际引用。
        let version: String
    }

    enum RelationEdit: Codable, Equatable, Sendable {
        case manual(OrganizationRelation.Kind, from: UUID, to: UUID, removed: OrganizationRelation? = nil)
        case accepted(OrganizationRelation)
        case removed(OrganizationRelation)
    }

    var groups: [GroupID: OrganizationArchive.Adjustment] = [:]
    var assignments: [UUID: GroupID] = [:]
    var offsets: [Node: CGSize] = [:]
    var summaries: [GroupID: SummaryEdit] = [:]
    var relations: [RelationEdit] = []
}

extension ChapterMapEdits.RelationEdit {
    // 一条个人线只遮住同义的移除决定。跨版暂缺建议时仍能找回它的准确依据。
    var removedSuggestion: OrganizationRelation? {
        switch self {
        case .manual(_, _, _, let removed): removed
        case .removed(let link): link
        case .accepted: nil
        }
    }

    var key: OrganizationRelation.Key {
        switch self {
        case .accepted(let link), .removed(let link): return link.key
        case .manual(let kind, let from, let to, _):
            return .init(kind: kind, from: from, to: to)
        }
    }
}

extension ChapterOutline.Source {
    // 无小标题的范围借章名显示。只换回旧章名，是否确实存在这个范围仍由调用方核对。
    func beforeChapterRename(from old: ChapterMaterials, to title: String) -> Self? {
        guard old.chapterVerified, old.chapter != title, heading == nil, self.title == title else { return nil }
        return Self(title: old.chapter, pages: pages, startOffset: startOffset, endOffset: endOffset,
                    heading: nil, depth: depth, needsReview: needsReview)
    }
}

extension ChapterMapEdits {
    mutating func followChapterRename(from old: ChapterMaterials, to title: String,
                                      sections: [ChapterMaterials.Section]) {
        guard old.chapterVerified, old.chapter != title else { return }
        let saved = Set(old.sections.map { SectionKey(source: $0.source) })
        var replacements: [SectionKey: SectionKey] = [:]
        for section in sections {
            let source = section.source
            guard let prior = source.beforeChapterRename(from: old, to: title) else { continue }
            let before = SectionKey(source: prior)
            // 整理后才新增的手写或跨节选段，可能只在实时材料中生成整页待核对组。
            let unplacedPage = source.needsReview && source.depth == 0 && source.pages.count == 1
                && old.pages.contains(source.pages) && source.startOffset == 0 && source.endOffset == nil
                && !section.cards.isEmpty && section.cards.allSatisfy(\.needsReview)
            if saved.contains(before) || unplacedPage { replacements[before] = SectionKey(source: source) }
        }
        guard !replacements.isEmpty else { return }

        func group(_ id: GroupID) -> GroupID {
            // 实时组只承接手动归组和布局。提炼及其决定必须有原索引中的完整范围。
            if case .ai = id.kind, !saved.contains(id.section) { return id }
            return GroupID(section: replacements[id.section] ?? id.section, kind: id.kind)
        }
        func move<Key: Hashable, Value>(_ entries: inout [Key: Value], using replace: (Key) -> Key) {
            for (key, value) in entries {
                let target = replace(key)
                // 旧档可能已在两个章名下分别做过调整。保留两份，以目标章名下的明确决定为准。
                guard target != key, entries[target] == nil else { continue }
                entries[target] = value
                entries[key] = nil
            }
        }
        move(&groups, using: group)
        move(&summaries, using: group)
        assignments = assignments.mapValues(group)
        move(&offsets) { node in
            switch node {
            case .section(let key): .section(replacements[key] ?? key)
            case .group(let id): .group(group(id))
            case .card: node
            }
        }
    }

    static func validOffset(_ value: CGSize) -> Bool {
        // 限制极端坐标，给画布合并节点边界、缩放及取整留出余量。
        abs(value.width) <= 1_000_000 && abs(value.height) <= 1_000_000
    }

    // 删卡和重整不能抹掉人工决定。这里只校验章范围与建议自身，
    // 仍能否找到对应的卡、附件和消息由投影再次核对。
    func valid(in materials: ChapterMaterials) -> Bool {
        func contains(_ anchor: TextAnchor) -> Bool {
            anchor.valid && anchor.page.bookID == materials.bookID && materials.pages.contains(anchor.page.index)
        }
        func validSection(_ section: SectionKey) -> Bool {
            let source = section.source
            return !source.pages.isEmpty && materials.pages.contains(source.pages)
                && source.heading.map(contains) != false
        }
        func validGroup(_ group: GroupID) -> Bool {
            guard validSection(group.section) else { return false }
            guard case .ai(let evidence) = group.kind else { return true }
            return evidence.personalSources?.isEmpty != true && evidence.anchors.allSatisfy {
                contains($0) && group.section.source.contains($0)
            }
        }
        for (node, value) in offsets {
            guard Self.validOffset(value) else { return false }
            switch node {
            case .section(let id): if !validSection(id) { return false }
            case .group(let id): if !validGroup(id) { return false }
            case .card: break
            }
        }
        for (id, edit) in summaries {
            let original = edit.original
            guard validGroup(id), !edit.version.isEmpty, original.kind == .summary,
                  id.section.source.id == original.sectionID, id.kind == .ai(Evidence(original)) else { return false }
            if case .revised(let text) = edit.decision, text.libraryNameKey.isEmpty { return false }
        }
        var keys = Set<OrganizationRelation.Key>()
        for relation in relations {
            let key = relation.key
            guard key.from != key.to, keys.insert(key).inserted else { return false }
            let evidence: OrganizationRelation?
            if case .accepted(let link) = relation { evidence = link }
            else { evidence = relation.removedSuggestion }
            if let link = evidence {
                guard link.key == key, contains(link.from.anchor), contains(link.to.anchor),
                      link.from.sectionID != link.to.sectionID else { return false }
            }
        }
        return groups.keys.allSatisfy(validGroup) && assignments.values.allSatisfy(validGroup)
    }
}
