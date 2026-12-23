import Foundation

/// 输入始终是读者看到的 PDF 页码。只在校验通过后转为从 0 起算的页索引。
enum ChapterEdit {
    case update(title: String, firstPage: Int)
    case split(title: String, firstPage: Int)
    case mergePrevious
    case mergeNext
}

enum ChapterEditError: LocalizedError {
    case emptyTitle, invalidPage, invalidChapter

    var errorDescription: String? {
        switch self {
        case .emptyTitle: "请输入章节名称。"
        case .invalidPage: "请填写允许范围内的 PDF 页码。"
        case .invalidChapter: "找不到要调整的章节，请返回目录重试。"
        }
    }
}

struct ChapterDraft {
    let book: Book
    private(set) var chapters: [Chapter]
    private var history: [[Chapter]] = []

    init(book: Book) {
        self.book = book
        chapters = book.chapters
    }

    var hasChanges: Bool { chapters != book.chapters }
    var canUndo: Bool { !history.isEmpty }
    var canReset: Bool { chapters != book.automaticChapters }

    func changes(from previous: [Chapter]) -> [Chapter] {
        let unchanged = Set(previous)
        return chapters.filter { !unchanged.contains($0) }
    }

    func startPages(at index: Int) -> ClosedRange<Int>? {
        guard chapters.indices.contains(index) else { return nil }
        if index == 0 { return 1...1 }
        return (chapters[index - 1].pages.lowerBound + 2)...chapters[index].pages.upperBound
    }

    func splitPages(at index: Int) -> ClosedRange<Int>? {
        guard chapters.indices.contains(index), chapters[index].pages.count > 1 else { return nil }
        let pages = chapters[index].pages
        return (pages.lowerBound + 2)...pages.upperBound
    }

    // 只计主来源页。一个附件或一条聊天消息都不额外占用一张卡。
    func cardCounts(on sourcePages: [Int]) -> [Int] {
        var counts = [Int](repeating: 0, count: chapters.count)
        var index = 0
        for page in sourcePages.sorted() where page >= 0 {
            while index < chapters.count && page >= chapters[index].pages.upperBound { index += 1 }
            guard index < chapters.count else { break }
            counts[index] += 1
        }
        return counts
    }

    mutating func apply(_ edit: ChapterEdit, at index: Int) throws {
        guard chapters.indices.contains(index) else { throw ChapterEditError.invalidChapter }
        var entries = chapters.map(\.entry)
        switch edit {
        case let .update(title, page):
            guard startPages(at: index)?.contains(page) == true else { throw ChapterEditError.invalidPage }
            entries[index] = OutlineEntry(title: title, start: page - 1)
        case let .split(title, page):
            guard splitPages(at: index)?.contains(page) == true else { throw ChapterEditError.invalidPage }
            entries.insert(OutlineEntry(title: title, start: page - 1), at: index + 1)
        case .mergePrevious:
            guard index > 0 else { throw ChapterEditError.invalidChapter }
            entries.remove(at: index)
        case .mergeNext:
            guard index + 1 < entries.count else { throw ChapterEditError.invalidChapter }
            entries.remove(at: index + 1)
        }
        replace(with: try Self.validated(entries, for: book))
    }

    mutating func reset() { replace(with: book.automaticChapters) }

    mutating func undo() {
        if let previous = history.popLast() { chapters = previous }
    }

    private mutating func replace(with next: [Chapter]) {
        guard next != chapters else { return }
        history.append(chapters)
        chapters = next
    }

    // 人工修订与自动书签不同。错序、越界、缺首页都需拒绝，不能通过排序或补页掩盖坏记录。
    static func validated(_ entries: [OutlineEntry], for book: Book) throws -> [Chapter] {
        guard entries.first?.start == 0 else { throw ChapterEditError.invalidPage }
        let uncertain = Dictionary(uniqueKeysWithValues: book.automaticChapters.filter(\.needsReview).map {
            ($0.pages.lowerBound, $0.title)
        })
        return try entries.indices.map { index in
            let entry = entries[index]
            let end = index + 1 < entries.count ? entries[index + 1].start : book.pageCount
            guard entry.start >= 0, entry.start < end, end <= book.pageCount else { throw ChapterEditError.invalidPage }
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.libraryNameKey.isEmpty else { throw ChapterEditError.emptyTitle }
            return Chapter(title: title, pages: entry.start..<end, needsReview: uncertain[entry.start] == title)
        }
    }
}
