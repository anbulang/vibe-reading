import PDFKit

/// 按章节一次扫描。取一段固定留在本机的正文，与个人材料、补充开关和重试次数无关。
struct OrganizationPassages {
    enum Passage { case none, unavailable, verified(TextAnchor) }
    private static let limit = 480

    private struct Line {
        let page: Int
        let range: NSRange
        let text: String
        let key: String
    }

    let title: String
    let author: String?
    let chapter: String?
    private let bookID: String
    private var reserved: Line?
    private var candidates: [String: [Line]] = [:]

    init(_ outline: ChapterOutline, cards: ChapterCards, supplements: Bool) throws {
        let book = outline.book
        bookID = book.id
        let attributes = outline.document.documentAttributes
        let original = attributes?[PDFDocumentAttribute.titleAttribute] as? String
        let printed = book.title == "本地 PDF · \(book.id.prefix(6).uppercased())" ? original : book.title
        func metadata(_ raw: String?) -> String? {
            guard let raw, Self.allowed(raw, bookID: book.id) else { return nil }
            return ChapterRetrieval.metadata(raw).outbound
        }
        title = metadata(printed) ?? "未命名书籍"
        author = metadata(attributes?[PDFDocumentAttribute.authorAttribute] as? String)
        chapter = metadata(outline.chapter.title)
        let names = [title, author, chapter, original].compactMap { $0 } + outline.sources.compactMap { $0.heading?.quote }
        var headings = Set(names.map { PDFText.titleDigest($0, bookID: book.id) })
        if let digest = book.originalTitleDigest { headings.insert(digest) }
        var rows: [Line] = []
        var counts: [String: Int] = [:]
        for index in outline.chapter.pages {
            try Task.checkCancellation()
            let lines = autoreleasepool { outline.document.page(at: index)?.string ?? "" }
            for raw in lines.split(whereSeparator: \.isNewline) {
                let text = String(raw).libraryNameKey
                let name = text.trimmingCharacters(in: PDFText.headingMargins)
                guard name.contains(where: \.isLetter), !ChapterRetrieval.resemblesPageLabel(name),
                      Self.allowed(text, bookID: book.id),
                      name.utf16.count > 240 || headings.isDisjoint(with: ChapterRetrieval.headingCandidates(name, bookID: book.id)),
                      let range = raw.range(of: text) else { continue }
                // 反复出现的页眉、页脚不能充当保留正文，也不作为补充依据。
                let key = PDFText.matchingText(text).replacing(/^\d+\s+|\s+\d+$/, with: "")
                counts[key, default: 0] += 1
                rows.append(Line(page: index, range: NSRange(range, in: lines), text: text, key: key))
            }
        }
        rows.removeAll { counts[$0.key] != 1 }
        reserved = rows.last
        // 只有一行时允许发送前面的选段，后半行仍作为固定保留范围。
        if rows.count == 1, let line = reserved {
            let suffix = String(line.text.suffix(max(1, line.text.count / 2)))
            let range = NSRange(location: NSMaxRange(line.range) - suffix.utf16.count, length: suffix.utf16.count)
            reserved = Line(page: line.page, range: range, text: suffix, key: line.key)
        }

        guard supplements else { return }
        let marked = Dictionary(grouping: cards.items.compactMap(\.source.text), by: \.page)
        for line in rows {
            try Task.checkCancellation()
            let key = PageKey(bookID: book.id, index: line.page)
            guard marked[key]?.contains(where: { anchor in
                anchor.ranges.contains { NSIntersectionRange($0, line.range).length > 0 }
            }) != true else { continue }
            guard let source = outline.sources.first(where: { section in
                !section.needsReview && section.pages.contains(line.page)
                    && (line.page != section.pages.lowerBound || line.range.location >= section.startOffset)
                    && (line.page != section.pages.upperBound - 1 || NSMaxRange(line.range) <= (section.endOffset ?? Int.max))
            }) else { continue }
            // 记下有未标记正文的小节，只有超限长行时也能说明没有覆盖此节。
            if let first = candidates[source.id]?.first, first.range.length <= Self.limit {
                // 末行可能还包含下一句，预算按实际选区核对。
                guard line.page == first.page, line.range.location - first.range.location < Self.limit else { continue }
                candidates[source.id, default: []].append(line)
            } else {
                candidates[source.id] = [line]
            }
        }
    }

    private static func allowed(_ value: String, bookID: String) -> Bool {
        !value.localizedCaseInsensitiveContains(bookID)
            && !value.localizedCaseInsensitiveContains("本地 PDF · \(bookID.prefix(6))")
            && !value.contains("\\") && !value.contains("://")
            // 排除等号等符号后的路径及紧贴正文的多级目录。保留 TCP/IP 这类普通名称。
            && value.firstMatch(of: #/(?:^|[^\p{L}\p{N}])(?:file:|[a-zA-Z]:|~|\.\.?)?/\S|/[^\s/]+/\S/#) == nil
    }

    func allows(_ text: String, anchor: TextAnchor? = nil) -> Bool {
        guard Self.allowed(text, bookID: bookID) else { return false }
        guard let reserved else { return false }
        if let anchor, anchor.page.index == reserved.page,
           anchor.ranges.contains(where: { NSIntersectionRange($0, reserved.range).length > 0 }) { return false }
        let excluded = PDFText.matchingText(reserved.text).filter { $0.isLetter || $0.isNumber }
        return !excluded.isEmpty && !PDFText.matchingText(text).filter { $0.isLetter || $0.isNumber }.contains(excluded)
    }

    /// 被过滤的行不能用相邻的候选下标跳过。原始间隔必须只有一次折行，行框也要连续。
    private func continues(_ previous: Line, into next: Line, on page: PDFPage, text: NSString) -> Bool {
        let start = NSMaxRange(previous.range)
        guard next.range.location > start, NSMaxRange(next.range) <= min(text.length, page.numberOfCharacters)
        else { return false }
        let gap = text.substring(with: NSRange(location: start, length: next.range.location - start))
        guard gap.allSatisfy(\.isWhitespace), gap.filter(\.isNewline).count == 1,
              let before = page.selection(for: previous.range)?.bounds(for: page),
              let after = page.selection(for: next.range)?.bounds(for: page) else { return false }
        let advance = before.midY - after.midY
        return advance > 0 && advance <= 2 * max(before.height, after.height)
            && before.minX < after.maxX && after.minX < before.maxX
    }

    private func sentence(_ lines: [Line], on page: PDFPage, text: NSString) -> NSRange? {
        guard let first = lines.first else { return nil }
        for (index, line) in lines.enumerated() {
            if index > 0, !continues(lines[index - 1], into: line, on: page, text: text) { break }
            // 保留句号和紧随的引号。小数点和词内句点不截句。
            if let stop = line.text.firstMatch(of: #/(?:[。！？!?]|\.(?=\s|$|[」』”’"）)]))[。！？!?」』”’"）)]*/#) {
                let end = line.range.location + line.text[..<stop.range.upperBound].utf16.count
                return NSRange(location: first.range.location, length: end - first.range.location)
            }
        }
        return nil
    }

    func passage(for section: ChapterOutline.Source, in outline: ChapterOutline) -> Passage {
        guard let lines = candidates[section.id], let first = lines.first else { return .none }
        guard let page = outline.document.page(at: first.page), let text = page.string as NSString?
        else { return .unavailable }
        // 只采信 PDF 真实连续选区。不能完整取到一句时，保留既有的单行原文入口。
        for range in [sentence(lines, on: page, text: text), first.range].compactMap({ $0 }) {
            guard range.length <= Self.limit, NSMaxRange(range) <= min(text.length, page.numberOfCharacters),
                  let selection = page.selection(for: range),
                  let anchor = TextAnchor.make(page: .init(bookID: bookID, index: first.page), ranges: [range],
                                               rects: selection.selectionsByLine().map { $0.bounds(for: page) },
                                               quote: text.substring(with: range), source: selection.string ?? ""),
                  section.contains(anchor), outline.matches(anchor), allows(anchor.quote, anchor: anchor) else { continue }
            return .verified(anchor)
        }
        return .unavailable
    }
}
