import PDFKit

/// 仅在同一后台任务内读取、核对 PDF 与原卡。跨任务只传 ChapterMaterials。
struct ChapterOutline {
    /// 首尾页允许只覆盖部分正文。所有偏移均为页内 UTF-16，尾端不含，nil 表示直到页末。
    struct Source: Codable, Equatable, Sendable, Identifiable {
        let title: String
        let pages: Range<Int>
        let startOffset: Int
        let endOffset: Int?
        let heading: TextAnchor?
        let depth: Int
        let needsReview: Bool

        var id: String {
            if heading != nil { return "heading-\(pages.lowerBound)-\(startOffset)" }
            return "range-\(pages.lowerBound)-\(startOffset)-\(pages.upperBound)-\(endOffset ?? -1)"
        }

        func contains(_ anchor: TextAnchor) -> Bool {
            let index = anchor.page.index
            guard pages.contains(index), anchor.valid else { return false }
            let start = index == pages.lowerBound ? startOffset : 0
            let end = index == pages.upperBound - 1 ? endOffset ?? Int.max : Int.max
            return anchor.ranges.allSatisfy { $0.location >= start && NSMaxRange($0) <= end }
        }
    }

    let book: Book
    let chapter: Chapter
    let document: PDFDocument
    let chapterVerified: Bool
    let sources: [Source]

    func matches(_ anchor: TextAnchor) -> Bool {
        document.allowsCopying && chapter.pages.contains(anchor.page.index)
            && anchor.canLocate(in: document, bookID: book.id)
    }

    static func read(book: Book, chapter: Chapter) throws -> ChapterOutline {
        try Task.checkCancellation()
        guard !chapter.pages.isEmpty, chapter.pages.lowerBound >= 0, chapter.pages.upperBound <= book.pageCount,
              book.chapters.contains(chapter), try AtomicFiles.checkType(book.url, .typeRegular),
              try BookLibrary.digest(book.url) == book.id, let pdf = PDFDocument(url: book.url),
              pdf.pageCount == book.pageCount else { throw RetrievalError.sourceChanged }
        var next = 0
        let continuous = book.chapters.allSatisfy { item in
            guard !item.pages.isEmpty, item.pages.lowerBound == next else { return false }
            next = item.pages.upperBound
            return true
        }
        let verified = continuous && next == book.pageCount && !chapter.needsReview
            && !book.chapterLoadFailed && pdf.allowsCopying
        let sources = verified ? try sections(in: pdf, bookID: book.id, chapter: chapter) : [
            Source(title: chapter.title, pages: chapter.pages, startOffset: 0, endOffset: nil,
                   heading: nil, depth: 0, needsReview: true)
        ]
        return Self(book: book, chapter: chapter, document: pdf, chapterVerified: verified, sources: sources)
    }
}

private extension ChapterOutline {
    struct Bookmark {
        let title: String
        let depth: Int
    }

    struct Boundary {
        let page: Int
        let heading: TextAnchor?
        let depth: Int
        var uncertain = false
        var unknownOffset = 0
        var offset: Int { heading?.ranges.first?.location ?? unknownOffset }
    }

    struct BookmarkIndex {
        var entries: [Int: [Bookmark]] = [:]
        var damagedAfter: Set<Int> = []
    }

    static func bookmarks(in pdf: PDFDocument, chapter: Chapter) throws -> BookmarkIndex {
        var result = BookmarkIndex()
        guard let root = pdf.outlineRoot else { return result }
        var previousPage: Int?
        func collect(_ parent: PDFOutline, depth: Int) throws {
            guard depth <= 32 else { return }
            for index in 0..<parent.numberOfChildren {
                try Task.checkCancellation()
                guard let item = parent.child(at: index) else { continue }
                let destination = item.destination ?? (item.action as? PDFActionGoTo)?.destination
                if let page = destination?.page, page.document === pdf, pdf.index(for: page) != NSNotFound {
                    let number = pdf.index(for: page)
                    previousPage = number
                    if depth > 0, chapter.pages.contains(number) {
                        let title = PDFText.matchingText(item.label?.libraryNameKey ?? "")
                        result.entries[number, default: []].append(Bookmark(title: title, depth: depth))
                    }
                } else if depth == 0 {
                    previousPage = nil
                } else if let previousPage, chapter.pages.contains(previousPage) {
                    // 目录顺序只能说明上一项之后存在断点，不能把下一页默认为上一节。
                    result.damagedAfter.insert(previousPage)
                }
                try collect(item, depth: depth + 1)
            }
        }
        try collect(root, depth: 0)
        return result
    }

    // 独立短行，要求有节号和标题。排除年份、页码、正文中的数字和完整句子。
    static func numbered(_ line: String) -> Bool {
        guard line.count <= 120, let last = line.last, !"。！？；.!?;".contains(last) else { return false }
        return line.wholeMatch(of: /(?:\d{1,3}(?:\.\d{1,3}){1,4}\s+|第[零一二三四五六七八九十百〇\d]{1,6}节\s*)\S.*/) != nil
    }

    static func boundaries(on page: PDFPage?, key: PageKey, bookmarks: [Bookmark]?) -> [Boundary] {
        let unknown = Boundary(page: key.index, heading: nil, depth: 0)
        guard let page, let text = page.string, !text.libraryNameKey.isEmpty else { return [unknown] }
        // nil 表示本章没有子目录；空数组表示本章有子目录，但没有指向此页的条目。
        if bookmarks?.isEmpty == true { return [] }
        let entries = Dictionary(grouping: bookmarks ?? [], by: \.title)
        var lines: [(key: String, range: Range<String.Index>)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let title = String(line).libraryNameKey
            let name = PDFText.matchingText(title)
            guard !name.isEmpty, bookmarks == nil ? numbered(name) : entries[name] != nil,
                  let range = line.range(of: title) else { continue }
            lines.append((name, range))
        }
        let counts = Dictionary(grouping: lines, by: \.key)
        var found: [Boundary] = []
        for line in lines {
            guard counts[line.key]?.count == 1, (entries[line.key]?.count ?? 1) == 1 else { continue }
            let range = NSRange(line.range, in: text)
            guard NSMaxRange(range) <= page.numberOfCharacters, let selection = page.selection(for: range),
                  let anchor = TextAnchor.make(page: key, ranges: [range],
                                               rects: selection.selectionsByLine().map { $0.bounds(for: page) },
                                               quote: String(text[line.range]), source: selection.string ?? ""),
                  !anchor.needsReview, anchor.matches(page) else { continue }
            found.append(Boundary(page: key.index, heading: anchor, depth: entries[line.key]?.first?.depth ?? 1))
        }
        // 同页还有无法定位的目录项时，保留能核对的入口，范围及卡片归属另行核对。
        if found.count != (bookmarks?.count ?? lines.count) {
            if found.isEmpty { return [unknown] }
            for i in found.indices { found[i].uncertain = true }
            if found[0].offset > 0 { found.insert(unknown, at: 0) }
        }
        return found
    }

    /// 同一上级下按正文顺序核对节号。冲突位置仍是边界，防止前一节跨过它吞并后文。
    static func verifiedNumbers(_ boundaries: [Boundary]) -> [Boundary] {
        var groups: [[Int]: [(position: Int, value: Int)]] = [:]
        var accepted: Set<Int> = []
        let chinese = NumberFormatter()
        chinese.locale = Locale(identifier: "zh_CN")
        chinese.numberStyle = .spellOut
        for (i, boundary) in boundaries.enumerated() {
            guard let anchor = boundary.heading else { continue }
            let title = PDFText.matchingText(anchor.quote)
            if title.hasPrefix("第") {
                let digits = String(title.dropFirst().prefix { $0 != "节" })
                if let value = Int(digits) ?? chinese.number(from: digits)?.intValue {
                    groups[[], default: []].append((i, value))
                }
            } else {
                var parts = title.prefix { !$0.isWhitespace }.split(separator: ".").compactMap { Int($0) }
                if let value = parts.popLast(), !parts.isEmpty { groups[parts, default: []].append((i, value)) }
            }
        }
        for (parent, items) in groups {
            // 单个小数可能是正文中的数量，需同级编号佐证。「第…节」本身已有标题标记。
            guard parent.isEmpty || items.count >= 2 else { continue }
            var highest = Int.min
            var increasing: Set<Int> = []
            for item in items {
                if item.value > highest { increasing.insert(item.position) }
                highest = max(highest, item.value)
            }
            var lowest = Int.max
            for item in items.reversed() {
                if item.value < lowest, increasing.contains(item.position) { accepted.insert(item.position) }
                lowest = min(lowest, item.value)
            }
        }
        var result: [Boundary] = []
        for (i, boundary) in boundaries.enumerated() {
            if accepted.contains(i) {
                result.append(boundary)
            } else if result.last?.heading != nil {
                result.append(Boundary(page: boundary.page, heading: nil, depth: 0, unknownOffset: boundary.offset))
            }
        }
        return result
    }

    static func sections(in pdf: PDFDocument, bookID: String, chapter: Chapter) throws -> [Source] {
        let index = try bookmarks(in: pdf, chapter: chapter)
        let usesNumbers = index.entries.isEmpty && index.damagedAfter.isEmpty
        var boundaries: [Boundary] = []
        for number in chapter.pages {
            try Task.checkCancellation()
            let page = PageKey(bookID: bookID, index: number)
            let entries = usesNumbers ? nil : index.entries[number] ?? []
            var found = autoreleasepool {
                Self.boundaries(on: pdf.page(at: number), key: page, bookmarks: entries)
            }
            if index.damagedAfter.contains(number) {
                for i in found.indices { found[i].uncertain = true }
                if found.isEmpty { found.append(Boundary(page: number, heading: nil, depth: 0)) }
            }
            if index.damagedAfter.contains(number - 1), found.first?.offset != 0 {
                found.insert(Boundary(page: number, heading: nil, depth: 0), at: 0)
            }
            boundaries += found
        }
        if usesNumbers { boundaries = verifiedNumbers(boundaries) }
        let start = chapter.pages.lowerBound
        if boundaries.first?.page != start || boundaries.first?.offset != 0 {
            boundaries.insert(Boundary(page: start, heading: nil, depth: 0), at: 0)
        }
        return boundaries.indices.map { i in
            let current = boundaries[i]
            let next = i + 1 < boundaries.count ? boundaries[i + 1] : nil
            let end = next.map { $0.page + ($0.offset == 0 ? 0 : 1) } ?? chapter.pages.upperBound
            return Source(title: current.heading?.quote ?? chapter.title, pages: current.page..<end,
                          startOffset: current.offset, endOffset: next.flatMap { $0.offset == 0 ? nil : $0.offset },
                          heading: current.heading, depth: current.depth, needsReview: current.heading == nil || current.uncertain)
        }
    }
}
