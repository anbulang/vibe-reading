import PDFKit

struct TextKey: Hashable, Sendable {
    let page: PageKey
    let ranges: [NSRange]
}

struct TextAnchor: Codable, Equatable, Sendable {
    var page: PageKey
    var ranges: [NSRange]
    var rects: [CGRect]
    var quote: String
    var needsReview: Bool

    var key: TextKey { .init(page: page, ranges: ranges) }
    var region: CGRect { rects.reduce(.null) { $0.union($1) } }
    var valid: Bool {
        !page.bookID.isEmpty && page.index >= 0 && !ranges.isEmpty && !rects.isEmpty
        && !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && ranges.allSatisfy { $0.length > 0 && $0.location >= 0 && $0.location <= Int.max - $0.length }
        && rects.allSatisfy { !$0.isEmpty && !$0.isInfinite && [$0.minX, $0.minY, $0.maxX, $0.maxY].allSatisfy(\.isFinite) }
    }

    static func make(page: PageKey, ranges: [NSRange], rects: [CGRect], quote: String, source: String) -> Self? {
        let nonempty = ranges.filter { $0.length > 0 && $0.location != NSNotFound }
        let split = zip(rects, rects.dropFirst()).contains { a, b in
            abs(a.midY - b.midY) < min(a.height, b.height) * 0.3
        }
        let value = Self(page: page, ranges: nonempty, rects: rects, quote: quote, needsReview: split || quote != source)
        return value.valid ? value : nil
    }

    // 永远不以相同字符串重新搜索，避免跳到别处的同名词。
    func selection(on page: PDFPage) -> PDFSelection? {
        guard valid, let doc = page.document else { return nil }
        let merged = PDFSelection(document: doc)
        for range in ranges {
            guard NSMaxRange(range) <= page.numberOfCharacters, let part = page.selection(for: range) else { return nil }
            merged.add(part)
        }
        return merged
    }

    func canLocate(in document: PDFDocument, bookID: String) -> Bool {
        guard !needsReview, page.bookID == bookID, (0..<document.pageCount).contains(page.index),
              let target = document.page(at: page.index) else { return false }
        return matches(target)
    }

    func matches(_ page: PDFPage) -> Bool {
        guard let selection = selection(on: page), selection.string == quote else { return false }
        let lines = selection.selectionsByLine().map { $0.bounds(for: page) }
        return lines.count == rects.count && zip(lines, rects).allSatisfy { a, b in
            abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5
            && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
        }
    }
}
