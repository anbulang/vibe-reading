import Foundation

enum ChapterStoreError: LocalizedError {
    case outdated, unreadable

    var errorDescription: String? {
        switch self {
        case .outdated: "书籍或目录已变化，请重新打开这本书再调整。"
        case .unreadable: "无法读取已保存的分章，已保留原记录。"
        }
    }
}

private struct ChapterFile: Codable {
    let version: Int
    let bookID: String
    let pageCount: Int
    let revision: UUID
    let automatic: Bool
    let entries: [OutlineEntry]
}

extension BookLibrary {
    private func chapterURL(for book: Book) -> URL {
        book.url.deletingLastPathComponent().appending(path: "chapters.json")
    }

    // 分章单独损坏时仍允许读写原书、笔迹与卡片。校验失败的文件不能被下次编辑覆盖。
    func restoringChapters(in book: Book) -> Book {
        var result = book
        result.chapters = book.automaticChapters
        result.chapterRevision = nil
        do {
            guard let bytes = try AtomicFiles.read(chapterURL(for: book), in: root) else { return result }
            let file = try JSONDecoder().decode(ChapterFile.self, from: bytes)
            guard file.version == 1, file.bookID == book.id, file.pageCount == book.pageCount,
                  file.automatic == file.entries.isEmpty else { throw ChapterStoreError.unreadable }
            if !file.automatic {
                result.chapters = try ChapterDraft.validated(file.entries, for: book)
            }
            result.chapterRevision = file.revision
        } catch {
            result.chapterLoadFailed = true
        }
        return result
    }

    /// 核对当前书、磁盘版本和原目录后再替换。整个操作在同一 actor 内，没有挂起点。
    func saveChapters(_ draft: ChapterDraft, for book: Book) throws -> Book {
        guard !book.chapterLoadFailed, !draft.book.chapterLoadFailed else { throw ChapterStoreError.unreadable }
        guard draft.book.id == book.id, draft.book.url == book.url, draft.book.pageCount == book.pageCount,
              draft.book.chapterRevision == book.chapterRevision, draft.book.chapters == book.chapters,
              try isCurrent(book) else { throw ChapterStoreError.outdated }
        let current = restoringChapters(in: book)
        guard !current.chapterLoadFailed else { throw ChapterStoreError.unreadable }
        guard current.chapterRevision == book.chapterRevision, current.chapters == book.chapters else {
            throw ChapterStoreError.outdated
        }
        guard draft.hasChanges else { return book }

        let entries = draft.chapters.map(\.entry)
        var updated = book
        updated.chapters = try ChapterDraft.validated(entries, for: book)
        // 恢复自动目录只记版本，不固化此时解析的书签。这样旧草稿也不会在恢复后重新生效。
        let automatic = updated.chapters == book.automaticChapters
        let file = ChapterFile(version: 1, bookID: book.id, pageCount: book.pageCount, revision: UUID(),
                               automatic: automatic, entries: automatic ? [] : entries)
        let data = try JSONEncoder().encode(file)
        try Task.checkCancellation()
        try writeChapters(data, chapterURL(for: book))
        updated.chapterRevision = file.revision
        return updated
    }
}
