import CryptoKit
import PencilKit

struct InkCandidate: Identifiable, Sendable {
    let id: String
    let revision: UInt64
    let strokeIDs: [String]
    let copy: InkAttachment
    var page: PageKey { copy.page }
}

enum ChapterInk {
    static func revalidatedCopy(_ candidate: InkCandidate, page: PageKey, ink: InkPage,
                                cards: ChapterCards, ignored: Set<String>) throws -> InkAttachment? {
        guard candidate.page == page, candidate.revision == ink.revision,
              candidate.copy.geometry == ink.geometry else { return nil }
        return try candidates(page: page, ink: ink, cards: cards, ignored: ignored)
            .first { $0.id == candidate.id && $0.strokeIDs == candidate.strokeIDs }?.copy
    }

    // 传入整本书的卡片。拆章后副本可能仍在另一章的原卡上。
    static func candidates(page: PageKey, ink: InkPage, cards: ChapterCards, ignored: Set<String>) throws -> [InkCandidate] {
        guard ink.geometry.valid, ink.version == 1 else { throw LibraryError.damaged }
        let drawing = try PKDrawing(data: ink.drawingData)
        var collected = Set<String>()
        for card in cards.items {
            for copy in card.attachments where copy.page == page {
                let saved = try PKDrawing(data: copy.drawingData)
                for stroke in saved.strokes { collected.insert(identity(stroke, in: copy.geometry)) }
            }
        }

        var pending: [Mark] = []
        for (index, stroke) in drawing.strokes.enumerated() {
            let ranges = stroke.maskedPathRanges
            guard !ranges.isEmpty,
                  StrokeSelection.contains(stroke, geometry: ink.geometry) else { continue }
            let id = identity(stroke, in: ink.geometry)
            guard !collected.contains(id) else { continue }
            let box = stroke.renderBounds.applying(ink.geometry.canvasToPage).intersection(ink.geometry.crop)
            guard !box.isEmpty else { continue }
            // 副本去重认原笔，预览及采纳还要核对当前可见范围。
            let visibleID = digest(id + ranges.map { "\($0.lowerBound)...\($0.upperBound)" }.joined(separator: ","))
            pending.append(Mark(index: index, box: box, id: visibleID))
        }

        return try groups(pending).compactMap { group in
            let ids = group.map(\.id)
            // 不使用整页版本作忽略键，别处增写时，同组仍保持忽略。
            let id = digest("\(page.bookID):\(page.index):" + ids.sorted().joined())
            guard !ignored.contains(id) else { return nil }
            let copy = try InkAttachment.copy(from: drawing, indices: IndexSet(group.map(\.index)),
                                              page: page, geometry: ink.geometry)
            return InkCandidate(id: id, revision: ink.revision, strokeIDs: ids, copy: copy)
        }
    }

    private struct Mark {
        let index: Int
        let box: CGRect
        let id: String
    }

    // 以 PDF 点为单位，允许同一行或字内最多约一个小字（12 pt）的间隔。
    // 只比较笔画之间的距离，避免大组包围框把内部的独立笔记圈入。
    private static func groups(_ marks: [Mark]) -> [[Mark]] {
        var remaining = marks
        var groups: [[Mark]] = []
        while let start = remaining.popLast() {
            var group = [start]
            var next = 0
            while next < group.count && !remaining.isEmpty {
                let nearby = group[next].box.insetBy(dx: -12, dy: -12)
                remaining.removeAll { mark in
                    guard nearby.intersects(mark.box) else { return false }
                    group.append(mark)
                    return true
                }
                next += 1
            }
            groups.append(group.sorted { $0.index < $1.index })
        }
        return groups.reversed()
    }

    // iPadOS 18 没有 PKStroke.id。投影到原页并量化至 0.01 pt，兼容画布缩放和重新编码。
    // 同一笔擦掉一部分仍算已收录；同处重写则靠落笔时间与笔刷种子区分。
    private static func identity(_ stroke: PKStroke, in geometry: PageGeometry) -> String {
        let transform = stroke.transform.concatenating(geometry.canvasToPage)
        var key = "\(stroke.path.creationDate.timeIntervalSinceReferenceDate):\(stroke.randomSeed):\(stroke.ink.inkType.rawValue)"
        for point in stroke.path {
            let p = point.location.applying(transform)
            key += ":\((p.x * 100).rounded()),\((p.y * 100).rounded())"
        }
        return digest(key)
    }

    private static func digest(_ key: String) -> String {
        Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }
}
