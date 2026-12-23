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
    private struct Passage {
        let page: Int
        let range: NSRange
        let text: String
        var words: Set<String>
        let repetitionKey: String
    }

    /// 在非 UI 线程调用，PDFDocument 和所有 PDFPage 只在本次检索中使用。
    static func context(book: Book, anchor: TextAnchor, question: String?) throws -> ChapterContext {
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
        // 旧书没有书名时，书库的显示占位包含摘要前缀，不能当作书名发出。
        let title = book.title == "本地 PDF · \(book.id.prefix(6).uppercased())"
            ? metadata(attributes?[PDFDocumentAttribute.titleAttribute] as? String) : metadata(book.title)
        let chapter = verifiedChapter(in: book, containing: pageIndex)
        var sources = [anchor]
        if let chapter, zip(anchor.ranges, anchor.ranges.dropFirst()).allSatisfy({ NSMaxRange($0) == $1.location }) {
            sources += try retrieve(pdf: pdf, chapter: chapter, anchor: anchor, question: question)
        }
        try Task.checkCancellation()
        return ChapterContext(title: title ?? "未命名书籍", author: author,
                              chapter: metadata(chapter?.title), sources: sources)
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

    private static func metadata(_ raw: String?) -> String? {
        guard let value = raw?.libraryNameKey, !value.isEmpty, !value.hasPrefix("/"),
              !value.contains("://"), !value.contains("\\") else { return nil }
        return String(value.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(160))
    }

    private static func retrieve(pdf: PDFDocument, chapter: Chapter, anchor: TextAnchor,
                                 question: String?) throws -> [TextAnchor] {
        func read(_ index: Int) -> [Passage] {
            autoreleasepool {
                guard let page = pdf.page(at: index), let text = page.string else { return [] }
                return split(text, on: page, index: index)
            }
        }
        let selected = terms(anchor.quote)
        let asked = terms(question ?? "")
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
        if let local, !anchor.quote.contains(local.text) { chosen.append(local) }
        func weight(_ matches: Set<String>) -> Double {
            matches.sorted().reduce(0) { total, word in
                total + log(1 + Double(passages.count) / Double(frequency[word, default: 1]))
            }
        }
        var ranked: [(item: Passage, score: Double)] = []
        for item in passages {
            try Task.checkCancellation()
            guard !item.words.isEmpty, !overlaps(item), appearances[item.repetitionKey] == 1,
                  !anchor.quote.contains(item.text) else { continue }
            let exact = item.words.intersection(selected)
            let context = item.words.intersection(related)
            let query = item.words.intersection(asked)
            // 孤立术语只有一处候选时才可单独命中，多义时要求同段语境或问题提供线索。
            let shared = exact.count + context.count
            let uniqueAlternative = selected.count == 1 && related.isEmpty &&
                exact.contains { frequency[$0] == 2 }
            guard !query.subtracting(selected).isEmpty || shared >= 2 ||
                  uniqueAlternative else { continue }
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
        // 即使短章的每段都命中，也不能靠补充材料拼出整章。重复页眉不算未提供的正文。
        if !chosen.isEmpty, passages.allSatisfy({ item in
            appearances[item.repetitionKey] != 1 || anchor.quote.contains(item.text) ||
                chosen.contains { $0.page == item.page && $0.range == item.range }
        }) {
            chosen.removeLast()
        }
        return chosen.compactMap { item in
            guard let page = pdf.page(at: item.page), NSMaxRange(item.range) <= page.numberOfCharacters,
                  let selection = page.selection(for: item.range), selection.string == item.text else { return nil }
            let lines = selection.selectionsByLine().map { $0.bounds(for: page) }
            guard let source = TextAnchor.make(page: PageKey(bookID: anchor.page.bookID, index: item.page),
                                               ranges: [item.range], rects: lines, quote: item.text, source: item.text),
                  !source.needsReview, source.matches(page) else { return nil }
            return source
        }
    }

    // PDFKit 的换行也可能是排版折行。仅连接相邻、未结句的两行，引用仍使用含换行的原始范围。
    private static func split(_ text: String, on page: PDFPage, index: Int) -> [Passage] {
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
                // 只对页首、页末的短行归一化页码，不改动正文或实际引用。
                let edge = start == text.startIndex || trimmed.endIndex == text.endIndex
                let key = edge && value.count <= 80
                    ? value.replacing(/^(第\s*|[Pp]age\s*)?\d+页?(\s|$)|\s(第\s*|[Pp]age\s*)?\d+页?$/, with: "#") : value
                result.append(Passage(page: index, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: text),
                                      text: value, words: terms(value), repetitionKey: key))
            }
        }
        func continues(_ previous: Range<String.Index>, into next: Range<String.Index>) -> Bool {
            guard !next.isEmpty, let last = text[previous].lastIndex(where: { !$0.isWhitespace }),
                  !"。！？.!?".contains(text[last]) else { return false }
            // characterBounds(at:) 的字形序号可能跳过换行符，按选区获取行框。
            let a = NSRange(previous, in: text), b = NSRange(next, in: text)
            guard NSMaxRange(b) <= page.numberOfCharacters,
                  let before = page.selection(for: a)?.bounds(for: page),
                  let after = page.selection(for: b)?.bounds(for: page) else { return false }
            let advance = before.midY - after.midY
            return advance > 0 && advance <= 2 * max(before.height, after.height)
        }
        var paragraph: Range<String.Index>?
        var priorLine: Range<String.Index>?
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byLines) { _, range, _, stop in
            if Task.isCancelled { stop = true; return }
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

    private static func terms(_ text: String) -> Set<String> {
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
