import Foundation

/// 仅记录本次整理已核对的两处选段。方向由 from 指向 to，对比只按卡片对去重。
struct OrganizationRelation: Codable, Equatable, Sendable {
    enum Kind: String, Codable { case support, contrast, prerequisite, example }

    struct Endpoint: Codable, Equatable, Sendable {
        let cardID: UUID
        let sectionID: String
        let anchor: TextAnchor

        func references(_ materials: ChapterMaterials) -> Bool {
            guard anchor.page.bookID == materials.bookID, materials.pages.contains(anchor.page.index),
                  !anchor.needsReview, let section = materials.sections.first(where: { $0.id == sectionID }),
                  !section.source.needsReview, section.source.contains(anchor) else { return false }
            return section.cards.contains { $0.id == cardID && !$0.needsReview }
        }
    }

    struct Key: Hashable, Sendable {
        let kind: Kind
        let from, to: UUID
    }

    var key: Key {
        let a = from.cardID, b = to.cardID
        if kind == .contrast && a.uuidString > b.uuidString { return Key(kind: kind, from: b, to: a) }
        return Key(kind: kind, from: a, to: b)
    }

    let kind: Kind
    let reason: String
    let from: Endpoint
    let to: Endpoint

    static func valid(_ relations: [OrganizationRelation], in materials: ChapterMaterials) -> Bool {
        var seen = Set<Key>()
        return relations.allSatisfy { $0.references(materials) && seen.insert($0.key).inserted }
    }

    func references(_ materials: ChapterMaterials) -> Bool {
        materials.chapterVerified && from.cardID != to.cardID && from.sectionID != to.sectionID
            && from.references(materials) && to.references(materials)
            && reason.utf16.count <= 240 && CloudChat.hasExplanation(reason)
    }
}
