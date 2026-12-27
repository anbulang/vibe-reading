import Foundation

/// 预览所见的章节及版次。点击时除核对这份快照外，还要重读原书、原卡或原页。
struct OrganizationReview: Sendable {
    let book: Book
    let archive: OrganizationArchive
    let pages: Range<Int>
    var previous = false

    var record: OrganizationArchive.Record? { archive.record(for: pages) }
    var edition: OrganizationArchive.Edition? { previous ? record?.previous : record?.latest }
    var chapter: Chapter? {
        guard let current = book.chapter(containing: pages.lowerBound), current.pages == pages else { return nil }
        return current
    }

    var usesLiveCards: Bool {
        guard !previous, archive.contents.bookID == book.id, !archive.isReadOnly, !book.chapterLoadFailed,
              archive.origin.chapterRevision == book.chapterRevision, let chapter, let edition else { return false }
        // 同版即使 PDF 禁止复制也能核对手写。跨版改名若改变章界可信状态，小节划分会变，沿用旧索引。
        return edition.chapterRevision == book.chapterRevision || edition.materials.chapterVerified == !chapter.needsReview
    }

    var canEdit: Bool {
        usesLiveCards && edition?.chapterRevision == book.chapterRevision && edition?.materials.chapter == chapter?.title
    }

    enum Change: Sendable {
        case title(ChapterMaterials.Section, String)
        case expanded(ChapterMaterials.Section, Bool)
        case ignore(InkCandidate)
        case ink(InkCandidate, text: String, target: ReadingCard?)
        case supplement(OrganizationItem)
        case cardTitle(ReadingCard, String)
    }

    func visibleItems(cards: ChapterCards, supplements: Bool) -> [OrganizationItem] {
        let adopted = cards.items.compactMap(\.acceptedSupplement)
        return edition?.items.filter { item in
            item.kind == .summary || (supplements && !adopted.contains {
                $0.id == item.id || $0.anchors.first?.key == item.anchors.first?.key
            })
        } ?? []
    }

    func suggestionsAreCurrent(cards: ChapterCards) async throws -> Bool {
        try await originalCards(matching: cards) != nil
    }

    private func originalCards(matching cards: ChapterCards) async throws -> ChapterCards? {
        guard canEdit, let chapter, let edition, edition.enhanced else { return nil }
        // 仅撤去本版已采纳的补充。原卡的其余内容仍按整理输入规则参与版本核对。
        var originals = cards
        for card in cards.items {
            guard let accepted = card.acceptedSupplement, edition.items.contains(accepted),
                  card.source.text == accepted.anchors.first else { continue }
            originals.update(card.id) { $0.acceptedSupplement = nil }
        }
        let input = OrganizationInput(book: book, chapter: chapter, cards: originals, supplements: true)
        return try await input.versioned().1 == edition.version ? originals : nil
    }

    func accepting(_ item: OrganizationItem, cards: ChapterCards, supplements: Bool) async throws -> ChapterCards {
        guard canEdit, let chapter, let edition, supplements, item.kind == .supplement, !item.needsReview,
              edition.enhanced, item.cardIDs.isEmpty, item.messageIDs.isEmpty, item.anchors.count == 1,
              let anchor = item.anchors.first, visibleItems(cards: cards, supplements: true).contains(item),
              item.references(edition.materials), cards.valid
        else { throw OrganizationStoreError.outdated }

        guard let originals = try await originalCards(matching: cards) else { throw OrganizationStoreError.outdated }
        let outline = try ChapterOutline.read(book: book, chapter: chapter)
        guard outline.chapterVerified, ChapterMaterials.make(outline: outline, cards: originals) == edition.materials,
              let section = outline.sources.first(where: { $0.id == item.sectionID }), !section.needsReview,
              case let .verified(original) = try OrganizationPassages(
                outline, materials: edition.materials, cards: originals, supplements: true
              ).passage(for: section, in: outline), original == anchor else { throw OrganizationStoreError.outdated }
        return try adding(item, to: cards)
    }

    // 落盘时按同一规则从原记录重建，确保只新增一张卡或只写入原卡的补充字段。
    fileprivate func adding(_ item: OrganizationItem, to cards: ChapterCards, newID: UUID = UUID()) throws -> ChapterCards {
        guard let edition, edition.items.contains(item), item.kind == .supplement, !item.needsReview,
              let anchor = item.anchors.first, !anchor.needsReview else { throw OrganizationStoreError.outdated }
        var next = cards
        if let existing = cards.items.first(where: { $0.source.text?.key == anchor.key }) {
            guard existing.source.text == anchor, existing.acceptedSupplement == nil,
                  !edition.materials.sections.lazy.flatMap(\.cards).contains(where: { $0.id == existing.id })
            else { throw OrganizationStoreError.outdated }
            next.update(existing.id) { $0.acceptedSupplement = item }
        } else {
            next.insert(ReadingCard(id: newID, source: .text(anchor), acceptedSupplement: item))
        }
        return next
    }

    func checkedInk(_ candidate: InkCandidate, ink: InkPage, cards: ChapterCards) throws -> InkAttachment {
        guard canEdit, candidate.page.bookID == book.id, pages.contains(candidate.page.index),
              let copy = try ChapterInk.revalidatedCopy(candidate, page: candidate.page, ink: ink,
                                                        cards: cards, ignored: archive.ignoredInkIDs)
        else { throw OrganizationStoreError.outdated }
        return copy
    }

    func accepting(_ candidate: InkCandidate, ink: InkPage, cards: ChapterCards, text: String,
                   target: ReadingCard?) throws -> ChapterCards {
        var copy = try checkedInk(candidate, ink: ink, cards: cards)
        copy.recognizedText = text.libraryNameKey.isEmpty ? nil : text
        if copy.recognizedText == nil { copy.inkOnly = true }
        var next = cards
        if let target {
            guard let current = cards[target.id], current.source == target.source,
                  current.source.page.bookID == book.id, pages.contains(current.source.page.index),
                  current.source.text != nil || current.attachments.first?.id == target.attachments.first?.id
            else { throw OrganizationStoreError.outdated }
            next.update(target.id) { $0.attachments.append(copy) }
        } else {
            next.insert(ReadingCard(id: UUID(), source: .ink(copy.page, copy.region), inkCopies: [copy]))
        }
        return next
    }

    enum Location: Sendable {
        case section(ChapterOutline.Source)
        case passage(ChapterOutline.Source, TextAnchor)
        case card(ReadingCard)
        case attachment(ReadingCard, InkAttachment)
        case candidate(InkCandidate)
    }

    enum Destination: Equatable, Sendable {
        case page(PageKey)
        case source(CardSource)
        case card(UUID, CardSource)
    }

    fileprivate func checkedCard(_ shown: ReadingCard, cards: ChapterCards) throws -> ReadingCard {
        guard let current = cards[shown.id], current.source == shown.source,
              current.source.page.bookID == book.id, pages.contains(current.source.page.index),
              current.source.text != nil || (current.attachments.first != nil
                && current.attachments.first == shown.attachments.first)
        else { throw OrganizationStoreError.outdated }
        return current
    }

    func destination(_ location: Location, cards: ChapterCards) async throws -> Destination {
        guard archive.contents.bookID == book.id, let edition else { throw OrganizationStoreError.outdated }
        let index = edition.materials
        func outline(at page: PageKey) throws -> ChapterOutline {
            guard page.bookID == book.id, pages.contains(page.index),
                  let current = book.chapter(containing: page.index) else { throw OrganizationStoreError.outdated }
            return try ChapterOutline.read(book: book, chapter: current)
        }
        func inkDestination(_ copy: InkAttachment) throws -> Destination {
            let live = try outline(at: copy.page)
            guard copy.valid, live.document.page(at: copy.page.index) != nil else { throw OrganizationStoreError.outdated }
            return .source(.ink(copy.page, copy.region))
        }
        switch location {
        case .section(let source):
            let key = PageKey(bookID: book.id, index: source.pages.lowerBound)
            let live = try outline(at: key)
            // 同页多节的新手写先归到实时的待核对组，不会先写入旧版索引。
            if source.heading == nil && usesLiveCards {
                let current = ChapterMaterials.make(outline: live, cards: cards)
                guard current.sections.contains(where: { $0.source == source }) else { throw OrganizationStoreError.outdated }
                return .page(key)
            }
            guard index.sections.contains(where: { $0.source == source }) else { throw OrganizationStoreError.outdated }
            guard let heading = source.heading else { return .page(key) }
            // 旧章拆分后小节截止位置可能变化。回看时核对原节归属与具体字句，不沿用旧范围写入。
            guard (!usesLiveCards || live.sources.contains(source)), source.contains(heading), live.matches(heading)
            else { throw OrganizationStoreError.outdated }
            return .source(.text(heading))
        case .passage(let source, let anchor):
            let live = try outline(at: anchor.page)
            // 改名后尚未重整，实时小节用新章名显示，提炼依据仍须对应存档中的完整原范围。
            let indexedSource: ChapterOutline.Source
            if usesLiveCards, live.chapterVerified, index.bookID == book.id, index.pages == live.chapter.pages,
               let prior = source.beforeChapterRename(from: index, to: live.chapter.title) {
                indexedSource = prior
            } else {
                indexedSource = source
            }
            guard (!usesLiveCards || live.sources.contains(source)), source.contains(anchor), live.matches(anchor),
                  source.heading?.canLocate(in: live.document, bookID: book.id) != false,
                  index.sections.contains(where: { $0.source == indexedSource }) else { throw OrganizationStoreError.outdated }
            return .source(.text(anchor))
        case .card(let shown):
            let current = try checkedCard(shown, cards: cards)
            let live = try outline(at: current.source.page)
            // 这里定位稳定原卡，是否可准确标出文字由阅读器对当前 PDF 再核验。
            guard live.document.page(at: current.source.page.index) != nil else { throw OrganizationStoreError.outdated }
            return .card(current.id, current.source)
        case .candidate(let candidate):
            return try inkDestination(candidate.copy)
        case .attachment(let shown, let copy):
            let current = try checkedCard(shown, cards: cards)
            guard shown.attachments.contains(copy), current.attachments.contains(copy)
            else { throw OrganizationStoreError.outdated }
            return try inkDestination(copy)
        }
    }
}

extension BookLibrary {
    func checkedReview(_ shown: OrganizationReview) throws -> OrganizationReview {
        let disk = try checkedOrganization(for: shown.book, origin: shown.archive.origin)
        guard shown.canEdit, disk.record(for: shown.pages)?.latest == shown.edition
        else { throw OrganizationStoreError.outdated }
        return OrganizationReview(book: shown.book, archive: disk, pages: shown.pages)
    }

    func editOrganization(_ change: OrganizationReview.Change, in shown: OrganizationReview,
                          ink: InkPage? = nil, cards: ChapterCards = .init()) throws {
        let latest = try checkedReview(shown)
        var disk = latest.archive
        guard let materials = latest.edition?.materials else { throw OrganizationStoreError.outdated }
        switch change {
        case .title(let section, _), .expanded(let section, _):
            guard let source = materials.sections.first(where: { $0.source == section.source })
            else { throw OrganizationStoreError.outdated }
            var adjustment = disk.adjustment(for: source, in: materials) ?? .init()
            if case .title(_, let title) = change {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                adjustment.title = trimmed.isEmpty ? nil : trimmed
            }
            if case .expanded(_, let expanded) = change { adjustment.expanded = expanded }
            disk.adjust(adjustment, section: source, in: materials)
        case .ignore(let candidate):
            guard let ink else { throw OrganizationStoreError.outdated }
            _ = try latest.checkedInk(candidate, ink: ink, cards: cards)
            disk.ignoredInkIDs.insert(candidate.id)
            disk.ignoredInkIDs.formUnion(candidate.strokeIDs)
        default:
            throw OrganizationStoreError.outdated
        }
        try saveOrganization(disk, for: shown.book)
    }
}

extension ReaderStore {
    // 读原页、核对卡片和替换 reader.json 在同一次调用中完成。失败不进入自动重试队列。
    func commitReview(_ review: OrganizationReview, original: ReaderRecord, change: OrganizationReview.Change,
                      accepted: ChapterCards? = nil) throws -> ReaderRecord {
        let book = review.book
        let disk = try loadRecord(book.id) ?? ReaderRecord()
        guard review.canEdit, disk.revision == original.revision, disk.cards == original.cards,
              try !hasPending(for: book.id), LibrarySourceVersion(book.url) == review.archive.origin.source
        else { throw OrganizationStoreError.outdated }
        var next = original
        switch change {
        case .ink(let candidate, let text, let target):
            guard let ink = try loadInk(candidate.page) else { throw OrganizationStoreError.outdated }
            next.cards = try review.accepting(candidate, ink: ink, cards: original.cards, text: text, target: target)
        case .cardTitle(let shown, let title):
            let current = try review.checkedCard(shown, cards: original.cards)
            guard current.customTitle == shown.customTitle else { throw OrganizationStoreError.outdated }
            let value = ReadingCard.cleanedField(title)
            guard current.customTitle != value else { return original }
            // 图中卡片不含草稿和未完成消息，只改完整原卡的标题。
            next.cards.update(current.id) { $0.customTitle = value }
        case .supplement(let item):
            guard let accepted, let card = accepted.items.first(where: { $0.acceptedSupplement == item }),
                  try review.adding(item, to: disk.cards, newID: card.id) == accepted
            else { throw OrganizationStoreError.outdated }
            next.cards = accepted
        default: throw OrganizationStoreError.outdated
        }
        next.revision += 1
        try Task.checkCancellation()
        try commitPreview(next, for: book.id)
        return next
    }
}
