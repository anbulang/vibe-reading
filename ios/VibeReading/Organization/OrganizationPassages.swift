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
        let ordinal: Int
        let afterStop: Bool
        let stops: [String.Index]
    }

    let title: String
    let author: String?
    let chapter: String?
    private let bookID: String
    private var reserved: Line?
    private var candidates: [String: [Line]] = [:]

    // 在同一原页上先找有姓名上下文的缩写，避免过滤一行后把下一行的姓氏当成新句。
    // 单个首字母需要署名等线索；其他情况保留句号，例如 “labelled A. We left.”
    private static func namePeriods(in page: String) -> Set<Int> {
        guard page.contains(".") else { return [] }
        let names = #/
            \b(?:
                (?:Dr|Mr|Mrs|Ms|Prof)\.\s+(?:[A-Z]\.\s+){0,3}
              | (?:[A-Z]\.\s+){2,3}
              | (?:[Bb]y|[Ff]rom|[Ww]ith)\s+[A-Z]\.\s+
            )(?!(?:We|They|He|She|It|The)\b)[A-Z][a-z]+
            /#
        var periods = Set<Int>()
        for name in page.matches(of: names) {
            for index in name.0.indices where page[index] == "." {
                periods.insert(index.utf16Offset(in: page))
            }
        }
        return periods
    }

    init(_ outline: ChapterOutline, materials: ChapterMaterials, cards: ChapterCards, supplements: Bool) throws {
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
        let sectionTitles = Set(outline.sources.compactMap { $0.heading?.quote })
        let names = [title, author, chapter, original].compactMap { $0 } + sectionTitles
        var headings = Set(names.map { PDFText.titleDigest($0, bookID: book.id) })
        if let digest = book.originalTitleDigest { headings.insert(digest) }
        var rows: [Line] = []
        var counts: [String: Int] = [:]
        var afterStop = true
        for index in outline.chapter.pages {
            try Task.checkCancellation()
            let lines = autoreleasepool { outline.document.page(at: index)?.string ?? "" }
            let namePeriods = supplements ? Self.namePeriods(in: lines) : []
            for (ordinal, raw) in lines.split(whereSeparator: \.isNewline).enumerated() {
                let text = String(raw).libraryNameKey
                guard let range = raw.range(of: text) else { afterStop = false; continue }
                let offset = range.lowerBound.utf16Offset(in: lines)
                // 在剔除高亮、路径及页眉之前记下原始句界，避免把被跳过的半句话当作新句。
                let canStart = afterStop
                // 行尾与行内共用句界。闭引号或括号只随句末标点保留，小数点和词内句点不截句。
                let stops = supplements ? text.matches(of: #/(?:[。！？!?]|\.(?=\s|$|[」』”’"）)]))[。！？!?」』”’"）)]*/#)
                    .filter { !namePeriods.contains(offset + $0.range.lowerBound.utf16Offset(in: text)) }
                    .map { $0.range.upperBound } : []
                afterStop = sectionTitles.contains(text) || stops.last == text.endIndex
                let name = text.trimmingCharacters(in: PDFText.headingMargins)
                guard name.contains(where: \.isLetter), !ChapterRetrieval.resemblesPageLabel(name),
                      Self.allowed(text, bookID: book.id),
                      name.utf16.count > 240 || headings.isDisjoint(with: ChapterRetrieval.headingCandidates(name, bookID: book.id))
                else { continue }
                // 反复出现的页眉、页脚不能充当保留正文，也不作为补充依据。
                let key = PDFText.matchingText(text).replacing(/^\d+\s+|\s+\d+$/, with: "")
                counts[key, default: 0] += 1
                rows.append(Line(page: index, range: NSRange(range, in: lines), text: text, key: key,
                                 ordinal: ordinal, afterStop: canStart, stops: stops))
            }
        }
        rows.removeAll { counts[$0.key] != 1 }
        reserved = rows.last
        // 只有一行时允许发送前面的选段，后半行仍作为固定保留范围。
        if rows.count == 1, let line = reserved {
            let suffix = String(line.text.suffix(max(1, line.text.count / 2)))
            let range = NSRange(location: NSMaxRange(line.range) - suffix.utf16.count, length: suffix.utf16.count)
            reserved = Line(page: line.page, range: range, text: suffix, key: line.key,
                            ordinal: line.ordinal, afterStop: line.afterStop, stops: [])
        }

        guard supplements else { return }
        // 只排除本版整理材料覆盖的原文。草稿和占位回复不改变建议的选句。
        let ids = Set(materials.sections.lazy.flatMap(\.cards).map(\.id))
        let anchors = cards.items.compactMap { ids.contains($0.id) ? $0.source.text : nil }
        let marked = Dictionary(grouping: anchors, by: \.page)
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
            candidates[source.id, default: []].append(line)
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

    private struct Excerpt {
        let rows: ArraySlice<Line>
        let range: NSRange
    }

    /// 先在已过滤的本节文字里找完整句。只比较标题实词的覆盖量，平分时保留靠前的原句。
    /// 句子可以跨行，遇到断开的行仍要在最终核对时拒绝，不能从折行中间另起一句。
    private func choices(_ lines: [Line], heading: String) -> [Excerpt] {
        let title = PDFText.matchingText(heading).replacing(/^第[零一二三四五六七八九十百〇\d]+节\s*/, with: "")
        let terms = ChapterRetrieval.terms(title).filter { $0.contains(where: \.isLetter) }
        let first = lines.firstIndex { $0.afterStop && $0.range.length <= Self.limit }
        // 如果下一行被过滤或行距不符，不能退回到以称谓或姓名首字母截断的一行。
        let fallback = lines.firstIndex {
            $0.afterStop && $0.range.length <= Self.limit && ($0.text.last != "." || $0.stops.last == $0.text.endIndex)
        }.map { index in
            let line = lines[index]
            let length = line.stops.first?.utf16Offset(in: line.text) ?? line.range.length
            return Excerpt(rows: lines[index...index], range: NSRange(location: line.range.location, length: length))
        }
        var early: Excerpt?
        var topics: [Excerpt] = []
        var score = 0
        var start: (row: Int, offset: Int)?
        var words = ""
        for (index, line) in lines.enumerated() {
            if Task.isCancelled { return [] }
            if index > 0, lines[index - 1].page != line.page || lines[index - 1].ordinal + 1 != line.ordinal {
                start = nil
                words = ""
            }
            var lower = line.text.startIndex
            for i in 0...line.stops.count {
                let complete = i < line.stops.count
                let end = complete ? line.stops[i] : line.text.endIndex
                defer {
                    lower = end
                    if complete { start = nil; words = "" }
                }
                guard let begin = line.text[lower..<end].firstIndex(where: { !$0.isWhitespace }) else { continue }
                let piece = NSRange(begin..<end, in: line.text)
                if start == nil {
                    guard i > 0 || line.afterStop else { continue }
                    start = (index, line.range.location + piece.location)
                }
                guard let start else { continue }
                let length = line.range.location + NSMaxRange(piece) - start.offset
                guard length <= Self.limit else { continue }
                words += String(line.text[begin..<end])
                guard complete else { words += " "; continue }
                let range = NSRange(location: start.offset, length: length)
                let item = Excerpt(rows: lines[start.row...index], range: range)
                if let first, start.row == first, start.offset == lines[first].range.location { early = item }
                // 折行句还要核实行距。只再留最早的同分单行句，避免定位失败就退回开场白。
                let canBackUp = topics.count == 1 && topics[0].rows.count > 1 && item.rows.count == 1
                guard !terms.isEmpty, score < terms.count || canBackUp else { continue }
                if let reserved, reserved.page == line.page, NSIntersectionRange(reserved.range, range).length > 0 { continue }
                let normalized = PDFText.matchingText(words).lowercased()
                guard terms.contains(where: normalized.contains) else { continue }
                let overlap = terms.intersection(ChapterRetrieval.terms(normalized)).count
                // 多词标题只共享一个词时仍取早期原句，避免只因一个常见词改选。
                guard overlap >= min(2, terms.count) else { continue }
                if overlap > score {
                    score = overlap
                    topics = [item]
                } else if overlap == score && canBackUp {
                    topics.append(item)
                }
            }
        }
        return topics + [early, fallback].compactMap { $0 }
    }

    func passage(for section: ChapterOutline.Source, in outline: ChapterOutline) -> Passage {
        guard let lines = candidates[section.id], !lines.isEmpty else { return .none }
        // 只给主题句及早期备选核对 PDFKit 行框和选区，不逐行创建选区。
        for choice in choices(lines, heading: section.title) {
            let range = choice.range
            guard let first = choice.rows.first, let page = outline.document.page(at: first.page),
                  let text = page.string as NSString?, range.length <= Self.limit,
                  NSMaxRange(range) <= min(text.length, page.numberOfCharacters),
                  zip(choice.rows, choice.rows.dropFirst()).allSatisfy({ continues($0, into: $1, on: page, text: text) }),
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
