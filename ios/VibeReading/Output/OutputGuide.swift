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

extension OutputViewState {
    private func cardCenter(in scene: ChapterMapScene) -> CGPoint? {
        guard let cardID, let frame = scene.layout.frames[.card(cardID)] else { return nil }
        return .init(x: frame.midX, y: frame.midY)
    }

    /// 临时折叠不随草稿保存。对准起点时只记卡号和倍率，手动平移仍记绝对坐标。
    mutating func saveMapPosition(_ viewport: ChapterMapViewport, in scene: ChapterMapScene) {
        mapScale = viewport.scale
        mapCenter = viewport.outputCenter
        guard let point = cardCenter(in: scene) else { return }
        // 全景下所有卡片的定位结果相同。局部视图按相同边界限位后精确比较。
        var focused = viewport
        focused.fit()
        guard viewport.scale > focused.scale else { return }
        focused.focus(on: point, scale: viewport.scale)
        if focused == viewport { mapCenter = nil }
    }

    func restoreMapPosition(_ input: inout ChapterMapInteraction, in scene: ChapterMapScene) {
        if let mapScale, let center = mapCenter ?? cardCenter(in: scene) {
            input.focus(on: center, scale: mapScale)
        } else if input.viewport.scale < 0.45 {
            if let center = cardCenter(in: scene) {
                input.focus(on: center, scale: 0.82)
            } else if cardID == nil {
                input.focus(on: .init(x: scene.layout.topic.midX, y: scene.layout.topic.midY), scale: 0.86)
            }
        }
    }
}

/// 引导态沿用真实分支、关系和卡片身份。只给出一个问题或短线索，原卡另行展开。
struct OutputGuide: Sendable {
    let map: ChapterMap
    let review: ChapterMapReview
    let candidates: [UUID]
    private let chapterVersion: String?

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

    // 先收到材料，再生成线索。画布随线索一起换版，避免选中已移除的卡。
    private let sceneID = UUID()

    func sceneRequest(temporary: [ChapterMap.Node: Bool]) -> ChapterMapRequest {
        .init(generation: sceneID, diagram: true, supplements: false, temporary: temporary)
    }

    init(snapshot: OrganizationSnapshot, supplements: Bool = false) {
        let projection = ChapterMap(review: snapshot.review, sections: snapshot.sections, cards: snapshot.cards,
                                    edits: snapshot.review.mapEdits, supplements: false,
                                    current: snapshot.suggestionsCurrent, writable: false)
        map = projection
        review = ChapterMapReview(projection)
        chapterVersion = try? Self.version(of: projection, snapshot: snapshot, supplements: supplements)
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

    // 对材料页所见内容取摘要。跳过临时视口、展开状态、存档时间和会话身份。
    private static func version(of map: ChapterMap, snapshot: OrganizationSnapshot, supplements: Bool) throws -> String {
        let edition = snapshot.review.edition
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var hash = SHA256()
        func add(_ value: some Encodable) throws {
            hash.update(data: try encoder.encode(value))
            hash.update(data: [0]) // JSON 中不含裸零字节，分隔相邻字段。
        }
        try add(edition?.version)
        try add(map.title)
        try add(edition?.materials.chapterVerified)
        try add([map.enhanced, map.partial])
        for section in map.sections {
            try add(section.source)
            try add(section.title)
        }
        for card in map.cards {
            try add(card.entry)
            try add(card.original)
            try add(card.sectionID)
            try add(card.manuallyGrouped)
        }
        for group in map.groups {
            try add(group.id.section.source.id)
            switch group.id.kind {
            case .section: try add("section")
            case .theme(let id): try add(id)
            case .ai: try add("ai")
            }
            try add(group.title)
            try add(group.cardIDs)
            try add([group.hasPersonalTitle, group.retained])
        }
        for summary in map.summaries where summary.text != nil {
            // 非字符串字典键和集合不受 sortedKeys 保证，按稳定编码排列依据。
            var item = summary.original
            let sources = try item.personalSources?.map { try encoder.encode($0).base64EncodedString() }.sorted()
            let digests = try item.textDigests?.map { key, digest in
                try encoder.encode(key).base64EncodedString() + ":" + digest.base64EncodedString()
            }.sorted()
            item.personalSources = nil
            item.textDigests = nil
            try add(item)
            try add(sources)
            try add(digests)
            try add(summary.decision)
            try add(summary.needsReview)
        }
        // 引导画布不显示待采纳补充，材料页按当时的开关显示。
        if supplements, let edition {
            let items = snapshot.review.visibleItems(cards: snapshot.cards, supplements: true)
            for item in items where item.kind == .supplement && item.references(edition.materials) {
                try add(item)
                try add(map.current)
            }
        }
        for relation in map.relations {
            try add(relation.kind)
            try add([relation.from, relation.to])
            try add([relation.origin == .manual, relation.origin == .accepted, relation.needsReview])
            try add(relation.suggestion)
        }
        return Data(hash.finalize()).base64EncodedString()
    }

    func hint(_ id: UUID?) -> OutputHint {
        guard let id else {
            return OutputHint(cardID: nil, version: chapterVersion ?? "unverified", previous: map.previous)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let card = map[id], let data = try? encoder.encode(card.original) else {
            return OutputHint(cardID: id, version: "unverified")
        }
        return OutputHint(cardID: id, version: Data(SHA256.hash(data: data)).base64EncodedString())
    }

    func matches(_ hint: OutputHint) -> Bool {
        guard hint.version != "unverified" else { return false }
        let current = self.hint(hint.cardID)
        return current.previous == hint.previous && current.version == hint.version
    }

    func referenceLabel(_ hint: OutputHint) -> String {
        if hint.cardID == nil {
            if hint.previous == true { return "章节材料 · 查看时为上一版" }
            if hint.previous == nil { return "章节材料 · 旧记录无法核对" }
        }
        guard matches(hint) else { return "出处已变化或已删除" }
        return hint.cardID.flatMap { map[$0] }.map { review.position($0) } ?? "章节材料"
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

/// 只记录读者刚刚要求查看的版次。加载中、读取失败和随后自动刷新都不多记一次。
struct OutputMaterialVisit {
    var requestedPrevious: Bool?
    var loaded: OutputHint?

    mutating func take() -> OutputHint? {
        guard let requestedPrevious, let loaded, loaded.previous == requestedPrevious else { return nil }
        self.requestedPrevious = nil
        return loaded
    }
}
