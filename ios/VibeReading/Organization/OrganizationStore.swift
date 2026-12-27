import Foundation

enum OrganizationStoreError: LocalizedError {
    case outdated

    var errorDescription: String? { "书籍、目录或整理结果已变化，请重新查看。" }
}

private struct OrganizationFile: Codable {
    let format: Int
    let revision: UUID
    let contents: OrganizationArchive.Contents

    private func unique<T: Identifiable>(_ entries: [T]) -> Bool {
        Set(entries.map(\.id)).count == entries.count
    }

    // 先检查索引内部的页段与标题身份，打开出处时再对照实际 PDF 逐行核验。
    private func valid(_ source: ChapterOutline.Source, in index: ChapterMaterials) -> Bool {
        guard !source.pages.isEmpty, index.pages.contains(source.pages), source.startOffset >= 0,
              source.endOffset.map({ $0 > 0 }) != false else { return false }
        guard let heading = source.heading else { return true }
        return !heading.needsReview && heading.page.bookID == index.bookID
            && heading.page.index == source.pages.lowerBound && heading.quote == source.title
            && heading.ranges.first?.location == source.startOffset && source.contains(heading)
    }

    func validate(bookID: String, pageCount: Int?) throws {
        guard format == 1, contents.bookID == bookID else { throw LibraryError.damaged }
        var ranges = Set<Range<Int>>()
        for record in contents.records {
            let latest = record.latest
            let pages = latest.materials.pages
            guard ranges.insert(pages).inserted, !pages.isEmpty, pages.lowerBound >= 0,
                  pages.upperBound <= (pageCount ?? .max),
                  record.mapEdits?.valid(in: latest.materials) != false else { throw LibraryError.damaged }
            if case let .running(task) = record.status {
                guard task.bookID == bookID, task.pages == pages, task.version == latest.version,
                      task.chapterRevision == latest.chapterRevision else { throw LibraryError.damaged }
            }
            for edition in [latest, record.previous].compactMap({ $0 }) {
                let index = edition.materials
                guard !edition.version.isEmpty, record.processed.contains(edition.version),
                      index.bookID == bookID, index.pages == pages,
                      !index.sections.isEmpty, unique(index.sections), unique(index.sections.flatMap(\.cards)),
                      unique(edition.items), index.sections.allSatisfy({ valid($0.source, in: index) }),
                      edition.items.allSatisfy({ $0.references(index) }),
                      OrganizationRelation.valid(edition.relations, in: index) else { throw LibraryError.damaged }
            }
        }
    }
}

extension BookLibrary {
    func organizationArchive(for bookID: String) throws -> OrganizationArchive {
        let file = try localSource(for: bookID)
        guard let item = try shelf().first(where: { $0.id == bookID }),
              let source = LibrarySourceVersion(file),
              try verifySource(of: item, in: file.deletingLastPathComponent()) else { throw LibraryError.damaged }
        let url = file.deletingLastPathComponent().appending(path: "organization.json")
        let saved = try AtomicFiles.read(url, in: root).map { try JSONDecoder().decode(OrganizationFile.self, from: $0) }
        try saved?.validate(bookID: bookID, pageCount: item.pageCount)
        // 只校验分章文件，不重读 PDF 书签。自动目录只参与标记待核对项，不影响分章文件校验。
        let index = restoringChapters(in: Book(id: bookID, url: file, title: item.title,
                                               chapters: [], pageCount: item.pageCount ?? 0))
        // 目录修复后即使恢复原 revision，也不能接受损坏前的快照与请求。其他书仍可继续。
        let session = index.chapterLoadFailed ? UUID() : organizationSessions[bookID] ?? UUID()
        organizationSessions[bookID] = session
        let origin = OrganizationArchive.Origin(entryID: item.entryID, chapterLoadFailed: index.chapterLoadFailed,
                                                chapterRevision: index.chapterRevision, source: source,
                                                revision: saved?.revision, session: session)
        return OrganizationArchive(origin: origin, contents: saved?.contents ?? .init(bookID: bookID))
    }

    /// 每次修改从最新快照出发。遇到冲突重新读取，只在新快照上合并仍匹配的请求或编辑。
    func saveOrganization(_ archive: OrganizationArchive, for book: Book) throws {
        let disk = try organizationArchive(for: book.id)
        guard !disk.isReadOnly, archive.contents.bookID == book.id, archive.origin == disk.origin,
              try localSource(for: book.id) == book.url else { throw OrganizationStoreError.outdated }
        let current = restoringChapters(in: book)
        guard !current.chapterLoadFailed, current.chapterRevision == book.chapterRevision,
              current.chapters == book.chapters else { throw OrganizationStoreError.outdated }
        // 旧范围可以保留，只有本次新增或更改的章节必须仍在当前目录。
        for record in archive.records {
            let local = record.latest.materials
            if disk.record(for: local.pages) == record { continue }
            guard record.latest.chapterRevision == current.chapterRevision,
                  current.chapters.contains(where: { $0.pages == local.pages && $0.title == local.chapter })
            else { throw OrganizationStoreError.outdated }
        }
        let updated = OrganizationFile(format: 1, revision: UUID(), contents: archive.contents)
        try updated.validate(bookID: book.id, pageCount: book.pageCount)
        let data = try JSONEncoder().encode(updated)
        try Task.checkCancellation()
        try writeOrganization(data, book.url.deletingLastPathComponent().appending(path: "organization.json"))
    }
}
