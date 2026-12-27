import CryptoKit
import Foundation

struct OutputLayout {
    static let paperWidth: CGFloat = 760
    let left: CGFloat

    init(width: CGFloat, ratio: Double) {
        guard width >= 680, width.isFinite else { left = 0; return }
        let target = width * (ratio.isFinite ? ratio : 0.45)
        left = min(width - 370, width * 0.58, max(280, target))
    }

    static func paperScale(width: CGFloat) -> CGFloat { max(1, width) / paperWidth }
}

extension ChapterMapViewport {
    var outputCenter: CGPoint { canvasPoint(CGPoint(x: size.width / 2, y: size.height / 2)) }
}

/// 引导态沿用真实分支、关系和卡片身份。只给出一个问题或短线索，原卡另行展开。
struct OutputGuide: Sendable {
    let map: ChapterMap
    let review: ChapterMapReview
    let candidates: [UUID]
    private let version: String

    /// 讲解卡和朗读共用这一份安全输入，不持有原卡或完整材料。
    struct Clue: Sendable {
        let source: ChapterMapCardSource
        let text: String
        let page: Int
        let position: String

        var heading: String {
            switch source {
            case .accepted: "已采纳"
            case .handwriting: "已收录"
            default: source.rawValue
            }
        }

        var spoken: String { "\(position) · \(heading) · \(text)" }
    }

    private let clues: [UUID: Clue]
    var first: UUID? { candidates.first }

    init(snapshot: OrganizationSnapshot) {
        let projection = ChapterMap(review: snapshot.review, sections: snapshot.sections, cards: snapshot.cards,
                                    edits: snapshot.review.mapEdits, supplements: false,
                                    current: snapshot.suggestionsCurrent, writable: false)
        map = projection
        review = ChapterMapReview(projection)
        version = snapshot.review.edition?.version ?? "local"
        var ranked = [[UUID]](repeating: [], count: 4)
        var labels: [UUID: Clue] = [:]
        for card in projection.cards {
            let value = card.original
            let source: ChapterMapCardSource
            let label: String
            if value.acceptedSupplement != nil {
                source = .accepted
                label = "AI 补充"
            } else {
                let question = card.lastCollectedQuestion
                if !value.attachments.isEmpty { ranked[0].append(card.id) }
                else if value.note?.isEmpty == false { ranked[1].append(card.id) }
                else if question != nil { ranked[2].append(card.id) }
                else if value.displayHighlight != nil { ranked[3].append(card.id) }

                let handwritten = value.source.text == nil
                if let question {
                    source = .question
                    label = question
                } else if let title = value.customTitle.flatMap(ReadingCard.cleanedField) {
                    source = handwritten ? .handwritingTitle : .excerptTitle
                    label = title
                } else {
                    source = handwritten ? .handwriting : .excerpt
                    label = handwritten ? "我的手绘" : value.source.title
                }
            }
            let text = Self.shortClue(label, source: source, quote: value.source.text?.quote)
            labels[card.id] = Clue(source: source, text: text, page: value.source.page.index + 1,
                                   position: review.position(card))
        }
        clues = labels
        candidates = ranked.flatMap { $0 }
    }

    /// 只截去句末标点仍会读出整句。短摘录只留前半，独立关键词可完整保留。
    private static func shortClue(_ label: String, source: ChapterMapCardSource, quote: String?) -> String {
        let line = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let limit = source == .question ? 44 : 16
        let body = line.trimmingCharacters(in: PDFText.headingMargins)
        func words(_ text: String) -> String {
            text.filter { !$0.isWhitespace && !$0.isPunctuation }
        }
        // 同文标题也按摘录处理。读者实际提出的问题和另写的标题保持原来的长度限制。
        if let quote, body.count <= limit,
           source == .excerpt || ((source == .excerptTitle || source == .handwritingTitle)
                                  && words(line) == words(quote)) {
            var ranges: [Range<String.Index>] = []
            let fullRange = body.startIndex..<body.endIndex
            body.enumerateSubstrings(in: fullRange, options: .byWords) { _, range, _, _ in
                ranges.append(range)
            }
            if ranges == [fullRange], body == line, line == quote.libraryNameKey { return line }
            guard ranges.count >= 2 else { return "这处摘录" }
            // 中文按字控制披露量，英文用完整单词，避免只留下冠词或单字。
            let end: String.Index
            if body.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
                end = body.index(body.startIndex, offsetBy: (body.count + 1) / 2)
            } else {
                end = ranges[ranges.count / 2 - 1].upperBound
            }
            return String(body[..<end]) + "…"
        }
        return String(line.prefix(limit)) + (line.count > limit ? "…" : "")
    }

    func cardClue(_ id: UUID) -> Clue? { clues[id] }
    func clue(_ id: UUID?) -> String { id.flatMap { clues[$0]?.text } ?? map.title }
    func spokenClue(_ id: UUID) -> String { clues[id]?.spoken ?? map.title }

    func restored(_ id: UUID?) -> UUID? { id.flatMap { candidates.contains($0) ? $0 : nil } }

    func next(after id: UUID?) -> UUID? {
        guard let id, let index = candidates.firstIndex(of: id) else { return first }
        return candidates[(index + 1) % candidates.count]
    }

    func opening(_ id: UUID?) -> String {
        guard let id, let card = map[id] else { return "用自己的话，讲讲这一章。" }
        if !card.original.attachments.isEmpty { return "可以从你画过的图讲起。" }
        if card.original.note != nil { return "可以从你记下的想法讲起。" }
        if card.entry.messages.contains(where: { $0.kind == .question }) { return "试着回答你当时的问题。" }
        return "这处划线，你会怎样讲给别人听？"
    }

    func hint(_ id: UUID?) -> OutputHint {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var hash = SHA256()
        if let id, let card = map[id] {
            hash.update(data: (try? encoder.encode(card.original)) ?? Data())
        } else {
            hash.update(data: Data(version.utf8))
            for card in map.cards { hash.update(data: (try? encoder.encode(card.original)) ?? Data()) }
            for summary in map.summaries { hash.update(data: Data((summary.text ?? "").utf8)) }
        }
        return OutputHint(cardID: id, version: Data(hash.finalize()).base64EncodedString())
    }

    func matches(_ hint: OutputHint) -> Bool {
        if let id = hint.cardID, map[id] == nil { return false }
        return self.hint(hint.cardID).version == hint.version
    }

    /// 当前讲解的临时折叠与相机一起恢复。新讲解才自动展开起点，不写入材料或草稿。
    struct Folds {
        var temporary: [ChapterMap.Node: Bool]
        private var saved: [ChapterMap.Node: Bool]

        init(_ guide: OutputGuide, selected: UUID?) {
            temporary = guide.revealing(selected, in: [:])
            saved = Self.expansion(in: guide.map)
        }

        mutating func refresh(_ guide: OutputGuide) {
            let next = Self.expansion(in: guide.map)
            // 读者在完整材料中改过的分支以新布局为准，其他分支继续沿用本次讲解的选择。
            temporary = temporary.filter { node, _ in next[node] != nil && next[node] == saved[node] }
            saved = next
        }

        private static func expansion(in map: ChapterMap) -> [ChapterMap.Node: Bool] {
            var values: [ChapterMap.Node: Bool] = [:]
            for section in map.sections { values[.section(section.key)] = section.expanded }
            for group in map.groups { values[.group(group.id)] = group.expanded }
            return values
        }
    }

    func revealing(_ id: UUID?, in expanded: [ChapterMap.Node: Bool]) -> [ChapterMap.Node: Bool] {
        guard let id, let card = map[id] else { return expanded }
        var result = expanded
        result[.group(card.groupID)] = true
        var index: String? = card.groupID.section.source.id
        for section in map.sections.reversed() where section.id == index {
            result[.section(section.key)] = true
            index = section.parentID
        }
        return result
    }
}
