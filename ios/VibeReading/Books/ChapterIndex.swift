import PDFKit

struct OutlineEntry: Codable, Sendable {
    let title: String
    let start: Int
}

struct Chapter: Identifiable, Hashable, Sendable {
    let title: String
    let pages: Range<Int>
    var needsReview = false
    var id: Int { pages.lowerBound }
    var entry: OutlineEntry { .init(title: title, start: pages.lowerBound) }
    var pageLabel: String {
        pages.count == 1 ? "第 \(pages.upperBound) 页" : "第 \(pages.lowerBound + 1)–\(pages.upperBound) 页"
    }
}

enum ChapterIndex {
    static func chapters(in document: PDFDocument) -> [Chapter] {
        var entries = [OutlineEntry]()
        if let root = document.outlineRoot {
            for index in 0..<root.numberOfChildren {
                guard let item = root.child(at: index),
                      let destination = item.destination ?? (item.action as? PDFActionGoTo)?.destination,
                      let page = destination.page, page.document === document else { continue }
                let start = document.index(for: page)
                let title = item.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard start != NSNotFound else { continue }
                entries.append(.init(title: title, start: start))
            }
        }
        return make(pageCount: document.pageCount, entries: entries)
    }

    static func make(pageCount: Int, entries: [OutlineEntry]) -> [Chapter] {
        guard pageCount > 0 else { return [] }
        var starts = Set<Int>(), uncertain = Set<Int>()
        var ordered = entries.filter { entry in
            guard (0..<pageCount).contains(entry.start) else { return false }
            guard starts.insert(entry.start).inserted else {
                uncertain.insert(entry.start)
                return false
            }
            return true
        }.sorted { $0.start < $1.start }
        if ordered.first?.start != 0 {
            uncertain.insert(0)
            ordered.insert(.init(title: ordered.isEmpty ? "未识别章节" : "前置页", start: 0), at: 0)
        }
        return ordered.indices.map { index in
            let entry = ordered[index]
            let end = index + 1 < ordered.count ? ordered[index + 1].start : pageCount
            let missing = entry.title.libraryNameKey.isEmpty
            return Chapter(title: missing ? "第 \(entry.start + 1) 页" : entry.title,
                           pages: entry.start..<end, needsReview: missing || uncertain.contains(entry.start))
        }
    }
}
