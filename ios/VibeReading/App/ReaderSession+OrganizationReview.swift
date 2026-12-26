import Foundation

struct OrganizationSnapshot {
    let review: OrganizationReview
    let cards: ChapterCards
    let sections: [ChapterMaterials.Section]
    let readOnly: Bool
    let outdated: Bool
    let suggestionsCurrent: Bool
}

extension ReaderSession {
    var outputChapter: Chapter? { organization.latestChapter ?? chapter }

    func outputSnapshot(_ route: OrganizationRoute, previous: Bool) async throws -> OrganizationSnapshot {
        let archive = try await library.organizationArchive(for: route.bookID)
        guard route.entryID == nil || route.entryID == archive.origin.entryID else { throw OrganizationStoreError.outdated }
        let target: Book
        let cards: ChapterCards
        let unavailable: Bool
        if let book, book.id == route.bookID {
            target = book
            cards = record.cards
            unavailable = readOnly
        } else {
            target = try await library.organizationBook(id: route.bookID, origin: archive.origin)
            let loaded = try await BookRecord(for: target.id) { [store] id in try await store.loadForOpening(id) }
            let saved = try loaded.checked(for: target, allowReadOnly: true)
            cards = saved?.cards ?? ChapterCards()
            unavailable = saved == nil
        }
        guard target.chapterRevision == archive.origin.chapterRevision,
              target.chapterLoadFailed == archive.isReadOnly else { throw OrganizationStoreError.outdated }
        let review = OrganizationReview(book: target, archive: archive, pages: route.pages, previous: previous)
        let sections = try await review.sections(cards: cards)
        var stale = false
        if let edition = review.edition, let chapter = review.chapter {
            let input = OrganizationInput(book: target, chapter: chapter, cards: cards,
                                          supplements: cloudSettings.supplementsEnabled)
            stale = try await input.versioned().1 != edition.version
        }
        var suggestionsCurrent = !stale
        if stale, cloudSettings.supplementsEnabled, review.edition?.items.contains(where: { $0.kind == .supplement }) == true {
            suggestionsCurrent = try await review.suggestionsAreCurrent(cards: cards)
        }
        try Task.checkCancellation()
        return .init(review: review, cards: cards, sections: sections,
                     readOnly: unavailable || archive.isReadOnly, outdated: stale, suggestionsCurrent: suggestionsCurrent)
    }

    func review(_ change: OrganizationReview.Change, in shown: OrganizationReview) async throws {
        guard book?.id == shown.book.id, chapterSaving == false, !readOnly, shown.canEdit,
              book?.chapterRevision == shown.book.chapterRevision else { throw OrganizationStoreError.outdated }
        try await withReviewLock {
            let original = record
            switch change {
            case .title, .expanded:
                try await library.editOrganization(change, in: shown)
            case .ignore(let candidate):
                let ink = try await store.loadInk(candidate.page)
                try await library.editOrganization(change, in: shown, ink: ink, cards: original.cards)
            case .ink, .supplement:
                var accepted: ChapterCards?
                if case .supplement(let item) = change {
                    accepted = try await shown.accepting(item, cards: original.cards,
                                                          supplements: cloudSettings.supplementsEnabled)
                }
                let latest = try await library.checkedReview(shown)
                guard record.cards == original.cards, !readOnly, !inkSaving,
                      accepted == nil || cloudSettings.supplementsEnabled else { throw OrganizationStoreError.outdated }
                let next = try await store.commitReview(latest, original: original, change: change, accepted: accepted)
                record.revision = next.revision
                record.cards = next.cards
                return
            }
            try await organization.reload()
        }
    }

    /// 切书必须来自明确操作。查看存档、切换版次和浏览列表都不走这里。
    func activateOutput(_ review: OrganizationReview) async throws {
        _ = try await library.organizationBook(id: review.book.id, origin: review.archive.origin)
        if book?.id != review.book.id { try await open(.shelf(review.book.id)) }
        guard let book, book.id == review.book.id, book.chapterRevision == review.book.chapterRevision,
              book.chapters == review.book.chapters, book.title == review.book.title,
              try await library.isCurrent(book) else { throw OrganizationStoreError.outdated }
    }

    func openSource(_ location: OrganizationReview.Location, from snapshot: OrganizationSnapshot) async throws {
        let review = snapshot.review
        let current = book?.id == review.book.id
        let target = try await review.destination(location, cards: current ? record.cards : snapshot.cards)
        try await activateOutput(review)
        guard try await review.destination(location, cards: record.cards) == target
        else { throw OrganizationStoreError.outdated }
        pendingOutputLocation = target
    }
}
