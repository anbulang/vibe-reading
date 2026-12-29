import Foundation

struct OrganizationRoute: Hashable, Sendable {
    let bookID: String
    let pages: Range<Int>
    var entryID: UUID?
}

struct OrganizationCatalog: Sendable {
    struct Volume: Identifiable, Sendable {
        let id: String
        let title: String
        let entryID: UUID?
        let chapters: [Chapter]

        func route(for chapter: Chapter) -> OrganizationRoute {
            OrganizationRoute(bookID: id, pages: chapter.pages, entryID: entryID)
        }
    }

    var books: [Volume] = []
    var unavailable: [String] = []
    var single: OrganizationRoute? {
        guard books.count == 1, let volume = books.first,
              volume.chapters.count == 1, let chapter = volume.chapters.first else { return nil }
        return volume.route(for: chapter)
    }
}

extension BookLibrary {
    func organizationCatalog(
        visit: (OrganizationCatalog.Volume, OrganizationArchive) throws -> Void = { _, _ in }
    ) throws -> OrganizationCatalog {
        let shelf = try shelf()
        let codes = ShelfBook.distinguishingCodes(for: shelf)
        var result = OrganizationCatalog()
        for item in shelf {
            try Task.checkCancellation()
            let title = item.title + (codes[item.id].map { " · \($0)" } ?? "")
            do {
                let folder = try checkedFolder(for: item.id)
                guard try AtomicFiles.checkType(folder.appending(path: "organization.json"), .typeRegular) else { continue }
                let archive = try organizationArchive(for: item.id)
                var chapters: [Chapter] = archive.records.map {
                    let materials = $0.latest.materials
                    return Chapter(title: materials.chapter, pages: materials.pages)
                }
                chapters.sort { lhs, rhs in
                    lhs.id == rhs.id ? lhs.pages.upperBound < rhs.pages.upperBound : lhs.id < rhs.id
                }
                if !chapters.isEmpty {
                    let volume = OrganizationCatalog.Volume(id: item.id, title: title, entryID: item.entryID,
                                                            chapters: chapters)
                    try visit(volume, archive)
                    result.books.append(volume)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { result.unavailable.append(title) }
        }
        return result
    }
}

extension ChapterMaterials.Card {
    // 删掉手写卡首份附件会同时改变定位来源。先比对存档的首份，再过滤剩余附件。
    func matchesInkSource(of card: ReadingCard) -> Bool {
        guard card.source.text == nil else { return true }
        guard let first = attachmentIDs.first else { return false }
        return first == card.attachments.first?.id
    }
}

extension OrganizationReview {
    func previewRecord(in store: ReaderStore) async throws -> ReaderRecord? {
        let loaded = try await BookRecord(for: book.id) { id in try await store.loadForOpening(id) }
        return try loaded.checked(for: book, allowReadOnly: true)
    }

    /// 最新预览立即反映收录与删卡。回看存档只解析仍在原节的卡和仍存在的消息。
    func sections(cards: ChapterCards) async throws -> [ChapterMaterials.Section] {
        guard let index = edition?.materials else { return [] }
        if usesLiveCards, let chapter {
            let outline = try ChapterOutline.read(book: book, chapter: chapter)
            let live = ChapterMaterials.make(outline: outline, cards: cards)
            // 额外的待核对组随手写变化。真实小节必须仍对应原书标题和位置。
            guard index.sections.filter({ $0.source.heading != nil }).map(\.source)
                == live.sections.filter({ $0.source.heading != nil }).map(\.source)
            else { throw OrganizationStoreError.outdated }
            return live.sections
        }
        return index.sections.map { saved in
            var section = saved
            section.cards = saved.cards.compactMap { item in
                guard let card = cards[item.id], card.source.page.bookID == book.id,
                      saved.source.pages.contains(card.source.page.index),
                      card.source.text.map(saved.source.contains) != false,
                      item.matchesInkSource(of: card) else { return nil }
                let messages = Set(card.conversation.messages.map(\.id))
                let copies = Set(card.attachments.filter { pages.contains($0.page.index) }.map(\.id))
                return .init(id: item.id, needsReview: true, attachmentIDs: item.attachmentIDs.filter(copies.contains),
                             messages: item.messages.filter { messages.contains($0.id) })
            }
            return section
        }
    }
}
