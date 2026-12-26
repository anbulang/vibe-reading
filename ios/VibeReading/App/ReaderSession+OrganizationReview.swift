import Foundation

struct OrganizationSnapshot {
    let review: OrganizationReview
    let cards: ChapterCards
    let sections: [ChapterMaterials.Section]
    let active: Bool
    let recordUnavailable: Bool
    var readOnly: Bool { recordUnavailable || review.archive.isReadOnly }
    let outdated: Bool
    let suggestionsCurrent: Bool
}

extension ReaderSession {
    var outputChapter: Chapter? { organization.latestChapter ?? chapter }

    func outputSnapshot(_ route: OrganizationRoute, previous: Bool) async throws -> OrganizationSnapshot {
        let archive = try await library.organizationArchive(for: route.bookID)
        guard route.entryID == nil || route.entryID == archive.origin.entryID else { throw OrganizationStoreError.outdated }
        let target: Book
        if let book, book.id == route.bookID { target = book }
        else { target = try await library.organizationBook(id: route.bookID, origin: archive.origin) }
        guard target.chapterRevision == archive.origin.chapterRevision,
              target.chapterLoadFailed == archive.isReadOnly else { throw OrganizationStoreError.outdated }
        let review = OrganizationReview(book: target, archive: archive, pages: route.pages, previous: previous)
        let active = book?.id == route.bookID
        let saved: ReaderRecord?
        if active { saved = readOnly ? nil : record }
        else { saved = try await review.previewRecord(in: store) }
        let cards = saved?.cards ?? ChapterCards()
        let sections = try await review.sections(cards: cards)
        let status = try await review.materialStatus(cards: cards, supplements: cloudSettings.supplementsEnabled)
        try Task.checkCancellation()
        return .init(review: review, cards: cards, sections: sections, active: active,
                     recordUnavailable: saved == nil, outdated: status.outdated, suggestionsCurrent: status.suggestionsCurrent)
    }

    func canEditReview(_ shown: OrganizationReview) -> Bool {
        guard let book, book.id == shown.book.id, book.url == shown.book.url, book.title == shown.book.title,
              book.chapterRevision == shown.book.chapterRevision, book.chapters == shown.book.chapters,
              !book.chapterLoadFailed, !chapterSaving, !readOnly, shown.canEdit else { return false }
        return organization.archive?.origin.matchesSource(shown.archive.origin) != false
    }

    func review(_ change: OrganizationReview.Change, in shown: OrganizationReview) async throws {
        guard canEditReview(shown) else { throw OrganizationStoreError.outdated }
        try await withReviewLock {
            let original = record
            switch change {
            case .title, .expanded:
                try await library.editOrganization(change, in: shown)
            case .ignore(let candidate):
                let ink = try await store.loadInk(candidate.page)
                try await library.editOrganization(change, in: shown, ink: ink, cards: original.cards)
            case .ink, .supplement, .cardTitle:
                var accepted: ChapterCards?
                if case .supplement(let item) = change {
                    accepted = try await shown.accepting(item, cards: original.cards,
                                                          supplements: cloudSettings.supplementsEnabled)
                }
                let latest = try await library.checkedReview(shown)
                guard canEditReview(shown), record.cards == original.cards, !saving, !saveFailed, !inkSaving,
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
    func activateOutput(_ review: OrganizationReview, allowReadOnly: Bool = false) async throws {
        let initialBook = book?.id
        let target = try await library.organizationBook(id: review.book.id, origin: review.archive.origin)
        guard book?.id == initialBook, target.title == review.book.title, target.chapters == review.book.chapters
        else { throw OrganizationStoreError.outdated }
        if book?.id != review.book.id {
            try await open(.shelf(review.book.id), allowReadOnly: allowReadOnly)
        }
        guard let book, book.id == review.book.id, book.chapterRevision == review.book.chapterRevision,
              book.chapters == review.book.chapters, book.title == review.book.title
        else { throw OrganizationStoreError.outdated }
        if review.archive.isReadOnly {
            guard try await library.isCurrent(book) else { throw OrganizationStoreError.outdated }
        } else {
            _ = try await library.checkedOrganization(for: book, origin: review.archive.origin)
        }
    }

    func openSource(_ location: OrganizationReview.Location, from snapshot: OrganizationSnapshot) async throws {
        let review = snapshot.review
        let initialBook = book?.id
        let before: ChapterCards
        if initialBook == review.book.id { before = record.cards }
        else { before = try await review.previewRecord(in: store)?.cards ?? .init() }
        let target = try await review.destination(location, cards: before)
        guard book?.id == initialBook else { throw OrganizationStoreError.outdated }
        // 仅沿用预览已明确显示的阅读记录只读状态。目录损坏本身不放宽打开原记录的条件。
        try await activateOutput(review, allowReadOnly: snapshot.recordUnavailable)
        let current = record.cards
        guard try await review.destination(location, cards: current) == target,
              book?.id == review.book.id, book?.chapterRevision == review.book.chapterRevision,
              record.cards == current else { throw OrganizationStoreError.outdated }
        try Task.checkCancellation()
        pendingOutputLocation = target
    }
}
