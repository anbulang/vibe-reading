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
        var offset: Int { heading?.ranges.first?.location ?? 0 }
    }

    static func bookmarks(in pdf: PDFDocument, chapter: Chapter) throws -> [Int: [Bookmark]] {
        guard let root = pdf.outlineRoot else { return [:] }
        var result: [Int: [Bookmark]] = [:]
        func collect(_ parent: PDFOutline, depth: Int) throws {
            guard depth <= 32 else { return }
            for index in 0..<parent.numberOfChildren {
                try Task.checkCancellation()
                guard let item = parent.child(at: index) else { continue }
                let destination = item.destination ?? (item.action as? PDFActionGoTo)?.destination
                if let page = destination?.page, page.document === pdf {
                    let number = pdf.index(for: page)
                    if depth > 0, chapter.pages.contains(number) {
                        let title = PDFText.matchingText(item.label?.libraryNameKey ?? "")
                        result[number, default: []].append(Bookmark(title: title, depth: depth))
                    }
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

    static func sections(in pdf: PDFDocument, bookID: String, chapter: Chapter) throws -> [Source] {
        let index = try bookmarks(in: pdf, chapter: chapter)
        var boundaries: [Boundary] = []
        for number in chapter.pages {
            try Task.checkCancellation()
            let page = PageKey(bookID: bookID, index: number)
            boundaries += autoreleasepool {
                Self.boundaries(on: pdf.page(at: number), key: page, bookmarks: index.isEmpty ? nil : index[number] ?? [])
            }
        }
        if index.isEmpty {
            // 重复出现的整行可能是页眉。单个小数也可能是正文中的数量，需有同级编号佐证。
            let labels = boundaries.compactMap { $0.heading.map { PDFText.matchingText($0.quote) } }
            let unique = Dictionary(grouping: labels, by: { $0 }).filter { $0.value.count == 1 }.keys
            func prefix(_ title: String) -> String {
                title.prefix { !$0.isWhitespace }.split(separator: ".").dropLast().joined(separator: ".")
            }
            let groups = Dictionary(grouping: unique, by: prefix)
            boundaries.removeAll { item in
                guard let anchor = item.heading else { return false }
                let label = PDFText.matchingText(anchor.quote)
                return !unique.contains(label) || (!label.hasPrefix("第") && (groups[prefix(label)]?.count ?? 0) < 2)
            }
        }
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
