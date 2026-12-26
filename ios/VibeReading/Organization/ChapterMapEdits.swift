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
        let legacyID: UUID?

        init(_ item: OrganizationItem) {
            cards = Set(item.cardIDs)
            messages = Set(item.messageIDs)
            personalSources = item.personalSources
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
        // 备注和手写转写未逐条归档。同卡在新版中的内容可能不同。
        let version: String
    }

    enum RelationEdit: Codable, Equatable, Sendable {
        case manual(OrganizationRelation.Kind, from: UUID, to: UUID)
        case accepted(OrganizationRelation)
        case removed(OrganizationRelation)
    }

    var groups: [GroupID: OrganizationArchive.Adjustment] = [:]
    var assignments: [UUID: GroupID] = [:]
    var offsets: [Node: CGSize] = [:]
    var summaries: [GroupID: SummaryEdit] = [:]
    var relations: [RelationEdit] = []
}
