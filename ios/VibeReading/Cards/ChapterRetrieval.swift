import Foundation
import PDFKit

/// 只在设备上使用。发送时另行编码正文和书目信息，不序列化本地锚点。
struct ChapterContext: Sendable {
    let title: String
    let author: String?
    let chapter: String?
    let sources: [TextAnchor] // 首项始终是当次选段
}

enum RetrievalError: Error {
    case sourceChanged, selectionTooLong
}

enum ChapterRetrieval {
    private struct Headings {
        let names: Set<String>
        let paths: Set<String>
        let digests: Set<Data>
        let missingOriginalTitle: Bool
    }

    private struct Passage {
        let page: Int
        let range: NSRange
        let text: String
        var words: Set<String>
        let repetitionKey: String
    }

    /// 在非 UI 线程调用，PDFDocument 和所有 PDFPage 只在本次检索中使用。
    static func context(book: Book, anchor: TextAnchor, question: String?,
                        includeRelated: Bool = true) throws -> ChapterContext {
        try Task.checkCancellation()
        guard anchor.quote.count <= 3000 else { throw RetrievalError.selectionTooLong }
        let pageIndex = anchor.page.index
        guard anchor.page.bookID == book.id, anchor.valid, !anchor.needsReview,
              pageIndex < book.pageCount,
              try AtomicFiles.checkType(book.url, .typeRegular),
              try BookLibrary.digest(book.url) == book.id,
              let pdf = PDFDocument(url: book.url), pdf.pageCount == book.pageCount, pdf.allowsCopying,
              let page = pdf.page(at: pageIndex), anchor.matches(page) else {
            throw RetrievalError.sourceChanged
        }
        let attributes = pdf.documentAttributes
        let author = metadata(attributes?[PDFDocumentAttribute.authorAttribute] as? String)
        let pdfTitle = metadata(attributes?[PDFDocumentAttribute.titleAttribute] as? String)
        // 旧书没有书名时，书库的显示占位包含摘要前缀，不能当作书名发出。
        let title = book.title == "本地 PDF · \(book.id.prefix(6).uppercased())" ? pdfTitle : metadata(book.title)
        let chapter = verifiedChapter(in: book, containing: pageIndex)
        let chapterTitle = metadata(chapter?.title)
        var sources = [anchor]
        if includeRelated, let chapter, zip(anchor.ranges, anchor.ranges.dropFirst()).allSatisfy({ NSMaxRange($0) == $1.location }) {
            let names = Set([title.outbound, author.outbound, chapterTitle.outbound].compactMap {
                $0?.trimmingCharacters(in: headingMargins)
            }.map(PDFText.matchingText))
            // 书库改名后仍要识别印在页上的路径型原题，避免随相邻段落发出。
            let paths = Set([title.path, pdfTitle.path, author.path, chapterTitle.path].compactMap {
                $0.flatMap(pathHeadingKey)
            })
            var digests = Set(names.map { PDFText.titleDigest($0, bookID: book.id) })
            if let printed = pdfTitle.outbound { digests.insert(PDFText.titleDigest(printed, bookID: book.id)) }
            if let original = book.originalTitleDigest { digests.insert(original) }
            let headings = Headings(names: names, paths: paths, digests: digests,
                                    missingOriginalTitle: book.originalTitleDigest == nil)
            sources += try retrieve(pdf: pdf, chapter: chapter, headings: headings,
                                    anchor: anchor, question: question)
        }
        try Task.checkCancellation()
        return ChapterContext(title: title.outbound ?? "未命名书籍", author: author.outbound,
                              chapter: chapterTitle.outbound, sources: sources)
    }

    // 目录失效只限制补充材料，已经在原页核对过的选段仍可使用。
    private static func verifiedChapter(in book: Book, containing page: Int) -> Chapter? {
        guard !book.chapterLoadFailed else { return nil }
        var next = 0
        for chapter in book.chapters {
            guard !chapter.pages.isEmpty, chapter.pages.lowerBound == next else { return nil }
            next = chapter.pages.upperBound
        }
        guard next == book.pageCount, let chapter = book.chapter(containing: page), !chapter.needsReview
        else { return nil }
        return chapter
    }

    static func metadata(_ raw: String?) -> (path: String?, outbound: String?) {
        guard let value = raw?.libraryNameKey, !value.isEmpty else { return (nil, nil) }
        let line = value.split(whereSeparator: \.isNewline).joined(separator: " ")
        // 仅在开头识别文件 URL、盘符、主目录和相对路径，保留「TCP/IP」等书名。
        let pathPrefix = #/(?:file:|[a-z]:|~[^\s/]*|\.{1,2})[/]/#.ignoresCase()
        guard !value.hasPrefix("/"), !value.contains("://"), !value.contains("\\"),
              value.prefixMatch(of: pathPrefix) == nil else { return (line, nil) }
        return (nil, String(line.prefix(160)))
    }

    private static func retrieve(pdf: PDFDocument, chapter: Chapter, headings: Headings,
                                 anchor: TextAnchor, question: String?) throws -> [TextAnchor] {
        func read(_ index: Int) -> [Passage] {
            autoreleasepool {
                guard let page = pdf.page(at: index), let text = page.string else { return [] }
                return split(text, on: page, index: index, headings: headings)
            }
        }
        let selectionText = PDFText.matchingText(anchor.quote)
        let selected = terms(selectionText)
        let asked = terms(PDFText.matchingText(question ?? "")).subtracting(requestWords)
        func overlaps(_ item: Passage) -> Bool {
            item.page == anchor.page.index && anchor.ranges.contains { NSIntersectionRange($0, item.range).length > 0 }
        }
        // 长段的检索窗口会交叠，优先保留选段两侧都有正文的窗口。
        func margin(_ item: Passage) -> Int {
            guard let first = anchor.ranges.first, let last = anchor.ranges.last else { return 0 }
            return min(first.location - item.range.location, NSMaxRange(item.range) - NSMaxRange(last))
        }
        let origin = read(anchor.page.index)
        let local = origin.filter(overlaps).max { margin($0) < margin($1) }
        let related = (local?.words ?? []).subtracting(selected)
        // 按页释放 PDFKit 的临时选区，词频只统计与本次请求有关的词。
        let vocabulary = selected.union(asked).union(related)
        var passages = [Passage]()
        var appearances: [String: Int] = [:]
        var frequency: [String: Int] = [:]
        for index in chapter.pages {
            try Task.checkCancellation()
            let rows = index == anchor.page.index ? origin : read(index)
            for key in Set(rows.map(\.repetitionKey)) { appearances[key, default: 0] += 1 }
            for var item in rows {
                item.words.formIntersection(vocabulary)
                for word in item.words { frequency[word, default: 0] += 1 }
                passages.append(item)
            }
        }
        var chosen = [Passage]()
        if let local, !selectionText.contains(PDFText.matchingText(local.text)) { chosen.append(local) }
        func weight(_ matches: Set<String>) -> Double {
            matches.sorted().reduce(0) { total, word in
                total + log(1 + Double(passages.count) / Double(frequency[word, default: 1]))
            }
        }
        var ranked: [(item: Passage, score: Double)] = []
        for item in passages {
            try Task.checkCancellation()
            guard !item.words.isEmpty, !overlaps(item), appearances[item.repetitionKey] == 1,
                  !selectionText.contains(PDFText.matchingText(item.text)) else { continue }
            let exact = item.words.intersection(selected)
            let context = item.words.intersection(related)
            let query = item.words.intersection(asked)
            // 单凭问题中的一个新词匹配时，要求它只出现一次或至多覆盖本章五分之一的段落。
            let distinctQuestionTerm = query.subtracting(selected).contains { word in
                !word.allSatisfy(\.isNumber) && frequency[word, default: 0] <= max(1, passages.count / 5)
            }
            let shared = exact.union(context).union(query).count
            let uniqueAlternative = selected.count == 1 && related.isEmpty &&
                exact.contains { frequency[$0] == 2 }
            guard distinctQuestionTerm || shared >= 2 || uniqueAlternative else { continue }
            let score = weight(query) * 3 + weight(exact) * 2 + weight(context)
            ranked.append((item, score))
        }
        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let a = abs(lhs.item.page - anchor.page.index), b = abs(rhs.item.page - anchor.page.index)
            if a != b { return a < b }
            if lhs.item.page != rhs.item.page { return lhs.item.page < rhs.item.page }
            return lhs.item.range.location < rhs.item.range.location
        }
        for (item, _) in ranked {
            guard chosen.count < 3 else { break }
            if !chosen.contains(where: { $0.page == item.page && NSIntersectionRange($0.range, item.range).length > 0 }) {
                chosen.append(item)
            }
        }
        // 长段的窗口会交叠，合并选段和补充来源在各页的实际范围，直到有正文未提供。
        while !chosen.isEmpty, coversBody(passages, appearances: appearances, headings: headings,
                                          anchor: anchor, chosen: chosen) {
            chosen.removeLast()
        }
        return chosen.compactMap { item in
            guard let page = pdf.page(at: item.page), NSMaxRange(item.range) <= page.numberOfCharacters,
                  let selection = page.selection(for: item.range), selection.string == item.text else { return nil }
            let parts = selection.selectionsByLine()
            let lines = parts.map { $0.bounds(for: page) }
            guard var source = TextAnchor.make(page: PageKey(bookID: anchor.page.bookID, index: item.page),
                                               ranges: [item.range], rects: lines, quote: item.text, source: item.text),
                  source.matches(page) else { return nil }
            // PDFKit 可能把同一行上标后的句号单列。仅当末段是紧邻的句末标点、
            // 其余行框无歧义时接纳；原始换行、字符范围和行框全部保留。
            if source.needsReview {
                guard lines.count >= 2, let mark = parts.last?.string, isSentenceMark(mark),
                      item.text.hasSuffix(mark), adjacentMark(lines[lines.count - 2], lines[lines.count - 1]),
                      TextAnchor.make(page: source.page, ranges: source.ranges, rects: Array(lines.dropLast()),
                                      quote: item.text, source: item.text)?.needsReview == false else { return nil }
                source.needsReview = false
            }
            return source
        }
    }

    private static func coversBody(_ passages: [Passage], appearances: [String: Int], headings: Headings,
                                   anchor: TextAnchor, chosen: [Passage]) -> Bool {
        var covered = [Int: IndexSet]()
        func include(_ page: Int, _ range: NSRange) {
            covered[page, default: []].insert(integersIn: range.location..<NSMaxRange(range))
        }
        for range in anchor.ranges { include(anchor.page.index, range) }
        for item in chosen { include(item.page, item.range) }
        let excerpts = ([anchor.quote] + chosen.map(\.text)).map(PDFText.matchingText)
        var atChapterStart = true
        var possibleOldTitles = Set<Data>()
        for item in passages where appearances[item.repetitionKey] == 1 {
            // 书名可能来自导入文件名，改名后 PDF 元数据未必能识别它。章首扣除页码后
            // 独立、未结句的短行可能只是印刷书名，不能单凭它认定还有正文未发。
            if atChapterStart {
                let lines = item.text.split(whereSeparator: \.isNewline).filter {
                    !resemblesPageLabel($0.trimmingCharacters(in: headingMargins))
                }
                guard let first = lines.first else { continue }
                atChapterStart = false
                if lines.count == 1, first.count <= 80, let last = first.last, !"。！？.!?".contains(last) { continue }
            }
            let offsets = item.range.location..<NSMaxRange(item.range)
            let sent = covered[item.page, default: []]
            for gap in IndexSet(integersIn: offsets).subtracting(sent).rangeView {
                let range = NSRange(location: gap.lowerBound - item.range.location, length: gap.count)
                let gapText = (item.text as NSString).substring(with: range)
                let unsent = PDFText.matchingText(gapText.trimmingCharacters(in: .whitespacesAndNewlines))
                // 允许引用折行数字，但只剩疑似页码时不能据此认定仍有未提供的正文。
                if resemblesPageLabel(unsent.trimmingCharacters(in: headingMargins)) { continue }
                // 另一页出现的短句也可能已包含在选段或某个补充段落里。
                guard unsent.contains(where: { $0.isLetter || $0.isNumber }),
                      !excerpts.contains(where: { $0.contains(unsent) }) else { continue }
                // 只在核对剩余正文时比对带页码的书目和原题。同名正文仍可正常参与检索。
                let titles = headingCandidates(unsent, bookID: anchor.page.bookID)
                if !headings.digests.isDisjoint(with: titles) { continue }
                // 旧版已改名的书可能丢失原题。只剩一种独立短行时，它也可能是页脚书名。
                if headings.missingOriginalTitle, unsent.count <= 160, !unsent.contains(where: \.isNewline) {
                    if possibleOldTitles.isEmpty { possibleOldTitles = titles }
                    if !possibleOldTitles.isDisjoint(with: titles) { continue }
                }
                return false
            }
        }
        return true
    }

    private static let headingMargins = PDFText.headingMargins
    private static let pathLeadingMargins = headingMargins.subtracting(CharacterSet(charactersIn: "/\\.~"))

    // 保留路径前缀，忽略末尾的标点和分隔符。根目录 D:/ 仍须保留首个分隔符。
    private static func pathHeadingKey(_ raw: String) -> String? {
        let scalars = raw.unicodeScalars
        guard let separator = scalars.firstIndex(where: { $0 == "/" || $0 == "\\" }),
              let start = scalars.firstIndex(where: { !pathLeadingMargins.contains($0) }) else { return nil }
        let last = scalars.lastIndex(where: { !headingMargins.contains($0) }) ?? separator
        return PDFText.matchingText(String(scalars[start...max(separator, last)]))
    }

    static func resemblesPageLabel(_ line: String) -> Bool {
        let pattern = #/(?:page\s*|第\s*)?\d+(?:\s*页)?(?:\s*(?:/|of|共)\s*\d+(?:\s*页)?)?/#.ignoresCase()
        return line.wholeMatch(of: pattern) != nil
    }

    // 分隔符两侧分别尝试完整页码，避免把「年鉴 2026 / 1」的年份当成页码的一部分。
    // 只比对另一侧，不拆开 m2 等连续正文，也不改动选段。
    static func headingCandidates(_ text: String, bookID: String) -> Set<Data> {
        var candidates: Set<Data> = [PDFText.titleDigest(text, bookID: bookID)]
        guard text.contains(where: \.isNumber) else { return candidates }
        let line = text.trimmingCharacters(in: headingMargins)
        for index in line.indices {
            let separator = line[index]
            guard separator.isWhitespace || separator.isPunctuation || separator.isSymbol else { continue }
            let before = line[..<index].trimmingCharacters(in: headingMargins)
            let after = line[line.index(after: index)...].trimmingCharacters(in: headingMargins)
            if resemblesPageLabel(before) { candidates.insert(PDFText.titleDigest(after, bookID: bookID)) }
            if resemblesPageLabel(after) { candidates.insert(PDFText.titleDigest(before, bookID: bookID)) }
        }
        return candidates
    }

    // PDFKit 的换行也可能是排版折行。仅连接相邻、未结句的两行，引用仍使用含换行的原始范围。
    private static func isSentenceMark(_ text: String) -> Bool {
        text.count == 1 && "。！？.!?".contains(text)
    }

    private static func adjacentMark(_ before: CGRect, _ after: CGRect) -> Bool {
        let height = min(before.height, after.height)
        return abs(before.midY - after.midY) < 0.3 * height &&
            (-0.25 * height...height).contains(after.minX - before.maxX)
    }

    private static func split(_ text: String, on page: PDFPage, index: Int, headings: Headings) -> [Passage] {
        var result = [Passage]()
        func append(_ range: Range<String.Index>) {
            var row = text[range]
            while !row.isEmpty && !Task.isCancelled {
                var part = row.prefix(480)
                if part.endIndex == row.endIndex {
                    row = row[part.endIndex...]
                } else if let stop = part.suffix(240).lastIndex(where: { "。！？.!?".contains($0) }) {
                    part = part[...stop]
                    row = row[part.endIndex...]
                } else {
                    // 两个窗口间保留 96 字，避免长句中的术语和紧邻定义被硬拆开。
                    row = row[part.suffix(96).startIndex...]
                }
                guard let start = part.firstIndex(where: { !$0.isWhitespace }),
                      let end = part.lastIndex(where: { !$0.isWhitespace }) else { continue }
                let trimmed = part[start...end]
                let value = String(trimmed)
                let match = PDFText.matchingText(value)
                // 只对页首、页末的短行归一化页码，不改动正文或实际引用。
                let edge = start == text.startIndex || trimmed.endIndex == text.endIndex
                let key = edge && value.count <= 80
                    ? match.replacing(/^(第\s*|[Pp]age\s*)?\d+页?(\s|$)|\s(第\s*|[Pp]age\s*)?\d+页?$/, with: "#") : match
                result.append(Passage(page: index, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: text),
                                      text: value, words: terms(match), repetitionKey: key))
            }
        }
        func continues(_ previous: Range<String.Index>, into next: Range<String.Index>, mark: Bool = false) -> Bool {
            guard !next.isEmpty, let last = text[previous].lastIndex(where: { !$0.isWhitespace }),
                  !"。！？.!?".contains(text[last]) else { return false }
            // characterBounds(at:) 的字形序号可能跳过换行符，按选区获取行框。
            let a = NSRange(previous, in: text), b = NSRange(next, in: text)
            guard NSMaxRange(b) <= page.numberOfCharacters,
                  let before = page.selection(for: a)?.bounds(for: page),
                  let after = page.selection(for: b)?.bounds(for: page) else { return false }
            let advance = before.midY - after.midY
            if mark {
                if adjacentMark(before, after) { return true }
                guard advance >= 0.7 * before.height, abs(after.minX - before.minX) <= before.height else { return false }
            }
            return advance > 0 && advance <= 2 * max(before.height, after.height)
        }
        var paragraph: Range<String.Index>?
        var priorLine: Range<String.Index>?
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byLines) { _, range, enclosing, stop in
            if Task.isCancelled { stop = true; return }
            // 章题、书目信息和独立页码不是可补充的正文，也不能充当未提供的正文。
            let line = text[range].trimmingCharacters(in: headingMargins)
            if line.isEmpty, let previous = paragraph, let prior = priorLine,
               isSentenceMark(String(text[range])), continues(prior, into: range, mark: true) {
                append(previous.lowerBound..<range.upperBound)
                paragraph = nil
                priorLine = nil
                return
            }
            // 纯数字或分数也可能是折行的正文，只在页首、页末或有明确页码标记时排除。
            let edge = range.lowerBound == text.startIndex || enclosing.upperBound == text.endIndex
            let isPageLabel = resemblesPageLabel(line) &&
                (edge || line.hasSuffix("页") || line.lowercased().hasPrefix("page"))
            let pathHeading = !headings.paths.isEmpty &&
                pathHeadingKey(String(text[range])).map(headings.paths.contains) == true
            if line.isEmpty || headings.names.contains(PDFText.matchingText(line)) || pathHeading || isPageLabel {
                if let paragraph { append(paragraph) }
                paragraph = nil
                priorLine = nil
                return
            }
            if let previous = paragraph, let priorLine, continues(priorLine, into: range) {
                paragraph = previous.lowerBound..<range.upperBound
            } else {
                if let paragraph { append(paragraph) }
                paragraph = range.isEmpty ? nil : range
            }
            priorLine = range
        }
        if let paragraph { append(paragraph) }
        return result
    }

    private static let common: Set<String> = [
        "the", "and", "what", "how", "for", "this", "that", "are", "why", "when", "from",
        "its", "can", "does", "with", "means", "then", "there", "about", "which", "into",
        "如何", "这里", "这个", "为什么", "什么", "意思", "解释", "怎么", "一个", "对于", "是否", "多少",
        "时候", "设置", "表示", "可以", "需要", "使用", "具体", "例如", "内容"
    ]

    // 只从读者的提问里剔除请求套语，原书中的同名术语仍可检索。
    private static let requestWords: Set<String> = [
        "please", "explain", "clarify", "describe", "define", "tell", "help", "understand", "more",
        "give", "example", "examples", "meaning", "mean", "here", "would", "could", "you", "your",
        "请问", "请教", "麻烦", "帮忙", "帮我", "讲解", "说明", "一下", "解释一下", "分析", "详细",
        "讲讲", "举例", "例子", "理解", "介绍", "能否", "原文", "作者", "本章", "书中", "文中", "这段"
    ]

    static func terms(_ text: String) -> Set<String> {
        var words = Set<String>()
        // 用本机分词，避免把「阈值是」里的「值是」当成第二个共同词。
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { term, _, _, stop in
            if Task.isCancelled { stop = true; return }
            guard let word = term?.lowercased(), !common.contains(word),
                  word.count >= 2, word.contains(where: { $0.isLetter || $0.isNumber }) else { return }
            if word.count > 2 || word.allSatisfy(\.isNumber) || word.unicodeScalars.first?.properties.isIdeographic == true {
                words.insert(word)
            }
        }
        return words
    }
}
