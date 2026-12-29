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
    private let clues: [UUID: String]
    var first: UUID? { candidates.first }

    // 先收到材料，再生成线索。画布随线索一起换版，避免选中已移除的卡。
    private let sceneID = UUID()

    func sceneRequest(temporary: [ChapterMap.Node: Bool]) -> ChapterMapRequest {
        .init(generation: sceneID, diagram: true, supplements: false, temporary: temporary)
    }

    init(snapshot: OrganizationSnapshot) {
        let projection = ChapterMap(review: snapshot.review, sections: snapshot.sections, cards: snapshot.cards,
                                    edits: snapshot.review.mapEdits, supplements: false,
                                    current: snapshot.suggestionsCurrent, writable: false)
        map = projection
        review = ChapterMapReview(projection)
        version = snapshot.review.edition?.version ?? "local"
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
