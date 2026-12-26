import Foundation

extension ChapterMap {
    func projectSummaries(_ items: [OrganizationItem], edition: OrganizationArchive.Edition,
                          edits: ChapterMapEdits) -> [Summary] {
        let materials = edition.materials
        let keys = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0.key) })
        var result: [Summary] = []
        var seen = Set<GroupID>()
        for item in items where item.kind == .summary {
            guard let key = keys[item.sectionID] else { continue }
            let id = GroupID(section: key, kind: .ai(.init(item)))
            guard seen.insert(id).inserted else { continue }
            let edit = edits.summaries[id]
            let original = edit?.original ?? item
            let reliable = current && !item.needsReview && !original.needsReview && !key.source.needsReview
                && materials.chapterVerified && materials.sections.contains { $0.source == key.source }
                && (edit == nil || edit?.version == edition.version) && verifies(item)
            result.append(Summary(id: id, original: original, decision: edit?.decision, needsReview: !reliable))
        }
        // 重整后服务可能不再给这一组材料提炼。保留读者的修订供核查，不参与自动归组。
        for (id, edit) in edits.summaries.sorted(by: { $0.value.original.id.uuidString < $1.value.original.id.uuidString }) {
            guard !seen.contains(id), case .revised = edit.decision,
                  keys[edit.original.sectionID] == id.section else { continue }
            result.append(Summary(id: id, original: edit.original, decision: edit.decision, needsReview: true))
        }
        return result
    }

    private func verifies(_ item: OrganizationItem) -> Bool {
        let sources = item.cardIDs.compactMap { self[$0] }
        guard !sources.isEmpty, sources.count == item.cardIDs.count,
              sources.allSatisfy({ $0.sectionID == item.sectionID && !$0.entry.needsReview }),
              item.anchors.allSatisfy({ anchor in sources.contains { $0.source.text == anchor } }) else { return false }
        let messages = sources.flatMap(\.entry.messages).filter { !$0.needsReview }
        return Set(item.messageIDs).isSubset(of: messages.map(\.id))
    }

    func projectRelations(_ edition: OrganizationArchive.Edition, edits: ChapterMapEdits) -> [Relation] {
        var result: [Relation] = []
        var seen = Set<OrganizationRelation.Key>()
        func matches(_ endpoint: OrganizationRelation.Endpoint) -> Bool {
            guard let card = self[endpoint.cardID], card.sectionID == endpoint.sectionID,
                  card.source.text == endpoint.anchor,
                  let saved = edition.materials.sections.first(where: { $0.id == endpoint.sectionID }),
                  saved.source == card.section.source else { return false }
            return !card.entry.needsReview || !canEdit
        }

        func append(_ relation: OrganizationRelation, origin: Relation.Origin) {
            guard relation.references(edition.materials), matches(relation.from), matches(relation.to),
                  seen.insert(relation.key).inserted else { return }
            result.append(Relation(id: relation.key, from: relation.from.cardID, to: relation.to.cardID,
                                   origin: origin, suggestion: relation,
                                   needsReview: !current || !edition.relations.contains(relation)))
        }

        for edit in edits.relations {
            switch edit {
            case .manual(let kind, let from, let to):
                guard from != to, self[from] != nil, self[to] != nil else { continue }
                let reverse = kind == .contrast && from.uuidString > to.uuidString
                let key = OrganizationRelation.Key(kind: kind, from: reverse ? to : from, to: reverse ? from : to)
                guard seen.insert(key).inserted else { continue }
                result.append(Relation(id: key, from: from, to: to, origin: .manual, suggestion: nil, needsReview: false))
            case .accepted(let relation):
                append(relation, origin: .accepted)
            case .removed(let relation):
                if matches(relation.from), matches(relation.to) { seen.insert(relation.key) }
            }
        }
        for relation in edition.relations { append(relation, origin: .suggested) }
        return result
    }
}
