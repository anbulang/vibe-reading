import PDFKit

struct OutlineEntry {
    let title: String
    let start: Int
}

struct Chapter: Identifiable, Sendable {
    let title: String
    let pages: Range<Int>
    var id: Int { pages.lowerBound }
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
                entries.append(.init(title: title.isEmpty ? "第 \(start + 1) 页" : title, start: start))
            }
        }
        return make(pageCount: document.pageCount, entries: entries)
    }

    static func make(pageCount: Int, entries: [OutlineEntry]) -> [Chapter] {
        guard pageCount > 0 else { return [] }
        var starts = Set<Int>()
        var ordered = entries.filter { (0..<pageCount).contains($0.start) && starts.insert($0.start).inserted }
            .sorted { $0.start < $1.start }
        if ordered.first?.start != 0 {
            ordered.insert(.init(title: ordered.isEmpty ? "未识别章节" : "前置页", start: 0), at: 0)
        }
        return ordered.indices.map { index in
            let end = index + 1 < ordered.count ? ordered[index + 1].start : pageCount
            return Chapter(title: ordered[index].title, pages: ordered[index].start..<end)
        }
    }
}
