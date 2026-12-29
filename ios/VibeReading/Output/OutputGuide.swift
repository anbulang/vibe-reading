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
    private let chapterVersion: String?
    private let clues: [UUID: String]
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
        var labels: [UUID: String] = [:]
        for card in projection.cards {
            let value = card.original
            guard value.acceptedSupplement == nil else {
                labels[card.id] = "AI 补充"
                continue
            }
            let question = card.dialogue().last { $0.message.kind == .question }?.text
            if !value.attachments.isEmpty { ranked[0].append(card.id) }
            else if value.note?.isEmpty == false { ranked[1].append(card.id) }
            else if question != nil { ranked[2].append(card.id) }
            else if value.displayHighlight != nil { ranked[3].append(card.id) }
            let label = question ?? value.customTitle ?? (value.attachments.isEmpty ? value.source.title : "我的手绘")
            let singleLine = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let limit = question == nil ? 16 : 44
            labels[card.id] = String(singleLine.prefix(limit)) + (singleLine.count > limit ? "…" : "")
        }
        clues = labels
        candidates = ranked.flatMap { $0 }
    }

    func clue(_ id: UUID?) -> String { id.flatMap { clues[$0] } ?? map.title }
    func spokenClue(_ id: UUID) -> String {
        guard let card = map[id] else { return map.title }
        return "\(review.position(card)) · \(clue(id))"
    }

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
