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
            // 旧回包未保存文字摘要。优先恢复当时做决定时已核实的依据，
            // 不能从重整前刚改过的备注或手写反推旧建议。
            let saved = item.textDigests == nil ? edits.summaries.first { id, edit in
                guard id.section == key, edit.version == edition.version, edit.original.id == item.id else { return false }
                var original = edit.original
                original.textDigests = nil
                return original == item
            }?.value.original : nil
            let verified = current ? checkedCitations(saved ?? item) : nil
            let source = saved ?? verified ?? item
            let evidence = ChapterMapEdits.Evidence(source)
            let id = GroupID(section: key, kind: .ai(evidence))
            guard seen.insert(id).inserted else { continue }
            let edit = edits.summaries[id]
            let original = edit?.original ?? source
            let grounded = current && verified != nil && evidence.legacyID == nil && !item.needsReview
                && !original.needsReview
                && materials.chapterVerified && materials.sections.contains { $0.source == key.source }
            // 归属不明或尚未回答，仍可核对实际引用并纠正提炼，但不能自动归组。
            let cited = Set(item.messageIDs)
            let unanswered = item.cardIDs.contains { id in
                !cited.isDisjoint(with: self[id]?.entry.unansweredIDs ?? [])
            }
            result.append(Summary(id: id, original: original, decision: edit?.decision,
                                  needsReview: !grounded || key.source.needsReview || unanswered,
                                  canDecide: canEdit && grounded))
        }
        // 不再有相同依据时，保留读者修订供核对，不能拿旧决定覆盖新建议。
        var retained: [Summary] = []
        for (id, edit) in edits.summaries.sorted(by: { $0.value.original.id.uuidString < $1.value.original.id.uuidString }) {
            guard !seen.contains(id), case .revised = edit.decision,
                  keys[edit.original.sectionID] == id.section else { continue }
            retained.append(Summary(id: id, original: edit.original, decision: edit.decision,
                                    needsReview: true, canDecide: false))
        }
        return retained + result
    }

    private func checkedCitations(_ item: OrganizationItem) -> OrganizationItem? {
        typealias Citation = OrganizationItem.Citation
        let sources = item.cardIDs.compactMap { self[$0] }
        guard !sources.isEmpty, sources.count == item.cardIDs.count,
              sources.allSatisfy({ $0.sectionID == item.sectionID && !$0.entry.needsReview }),
              item.anchors.allSatisfy({ anchor in sources.contains { $0.source.text == anchor } }) else { return nil }
        var digests: [Citation: Data] = [:]
        for source in item.personalSources ?? [] {
            let key = Citation.personal(source)
            switch source {
            case .note(let id):
                guard let note = self[id]?.original.note, !note.libraryNameKey.isEmpty else { return nil }
                digests[key] = Citation.digest(note)
            case .ink(let id, let copy):
                guard let ink = self[id]?.original.attachments.first(where: { $0.id == copy && $0.inkOnly != true })
                else { return nil }
                if let text = ink.recognizedText {
                    guard !text.libraryNameKey.isEmpty else { return nil }
                    digests[key] = Citation.digest(text)
                } else {
                    // 临时 OCR 文字没有写回原卡。只能用这次回包实际引用的摘要。
                    guard let sent = item.textDigests?[key] else { return nil }
                    digests[key] = sent
                }
            }
        }
        let cited = Set(item.messageIDs)
        var verified = Set<UUID>()
        for card in sources {
            let trusted = Set(card.entry.messages.filter { !$0.needsReview }.map(\.id))
            for message in card.original.conversation.messages where cited.contains(message.id) {
                guard trusted.contains(message.id), verified.insert(message.id).inserted else { return nil }
                digests[.message(cardID: card.id, messageID: message.id)] = Citation.digest(message.text)
            }
        }
        guard verified == cited, item.textDigests == nil || item.textDigests == digests else { return nil }
        // 旧档只有来源编号。仅在本版和原卡仍匹配时补全可查到的依据，不猜测临时转写。
        var checked = item
        if !digests.isEmpty { checked.textDigests = digests }
        return checked
    }

    func projectRelations(_ edition: OrganizationArchive.Edition, edits: ChapterMapEdits) -> [Relation] {
        var result: [Relation] = []
        var seen = Set<OrganizationRelation.Key>()
        func matches(_ endpoint: OrganizationRelation.Endpoint) -> Bool {
            guard let card = self[endpoint.cardID], card.sectionID == endpoint.sectionID,
                  card.source.text == endpoint.anchor,
                  let saved = edition.materials.sections.first(where: { $0.id == endpoint.sectionID }),
                  saved.source == card.section.source else { return false }
            return !card.groupingNeedsReview || !editableEdition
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
