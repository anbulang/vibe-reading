import Foundation

extension OrganizationSnapshot {
    func chapterMap(supplements: Bool) -> ChapterMap {
        ChapterMap(review: review, sections: sections, cards: cards, edits: review.mapEdits,
                   supplements: supplements, current: suggestionsCurrent, writable: active && !readOnly)
    }
}

extension OrganizationReview {
    // 采纳过本版补充时，原卡版本已经变化，但其余建议仍可核对。预览和落盘共用判断。
    func materialStatus(cards: ChapterCards, supplements: Bool) async throws -> (outdated: Bool, suggestionsCurrent: Bool) {
        guard let edition, let chapter else { return (false, false) }
        let input = OrganizationInput(book: book, chapter: chapter, cards: cards, supplements: supplements)
        if try await input.versioned().1 == edition.version { return (false, true) }
        guard supplements, edition.items.contains(where: { $0.kind == .supplement }) else { return (true, false) }
        return (true, try await suggestionsAreCurrent(cards: cards))
    }
}

extension ReaderSession {
    func editMap(_ change: ChapterMapChange, from snapshot: OrganizationSnapshot) async throws {
        let shown = snapshot.review
        guard snapshot.active, !snapshot.readOnly, canEditReview(shown) else { throw OrganizationStoreError.outdated }
        if case .title(.card(let id), let title) = change {
            guard let card = snapshot.cards[id], snapshot.sections.contains(where: { $0.cards.contains { $0.id == id } })
            else { throw OrganizationStoreError.outdated }
            try await review(.cardTitle(card, title), in: shown)
            return
        }

        try await withReviewLock {
            let cards = record.cards
            let supplements = cloudSettings.supplementsEnabled
            let sections = try await shown.sections(cards: cards)
            let status = try await shown.materialStatus(cards: cards, supplements: supplements)
            // 等待普通保存和版本核对后重新检查。布局不写 reader.json，传给书库完整的已存卡片。
            guard try await !store.hasPending(for: shown.book.id), canEditReview(shown),
                  !saving, !saveFailed, !inkSaving, record.cards == cards, snapshot.cards == cards,
                  cloudSettings.supplementsEnabled == supplements else { throw OrganizationStoreError.outdated }
            try await library.editMap(change, in: shown, cards: cards, sections: sections, current: status.suggestionsCurrent)
            try await organization.reload()
        }
    }
}
