import CryptoKit
import PencilKit

struct InkCandidate: Identifiable, Sendable {
    let id: String
    let revision: UInt64
    // 原笔身份按书和页区分。整组 id 另外包含每笔的可见范围，供预览复核。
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

        let scope = "\(page.bookID):\(page.index):"
        func groupID(_ visibleIDs: [String]) -> String {
            digest(scope + visibleIDs.sorted().joined())
        }

        var pending: [Mark] = []
        let strokes = drawing.strokes
        for (index, stroke) in strokes.enumerated() {
            let ranges = stroke.maskedPathRanges
            guard let points = visiblePath(stroke, ranges: ranges, geometry: ink.geometry) else { continue }
            let id = identity(stroke, in: ink.geometry)
            let strokeID = digest(scope + "stroke:" + id)
            guard !collected.contains(id), !ignored.contains(strokeID) else { continue }
            let box = stroke.renderBounds.applying(ink.geometry.canvasToPage).intersection(ink.geometry.crop)
            guard !box.isEmpty else { continue }
            // 旧存档只记整组 id。单笔旧组可在分组前匹配，多笔旧组在分组后整组匹配。
            let visibleID = digest(id + ranges.map { "\($0.lowerBound)...\($0.upperBound)" }.joined(separator: ","))
            guard ignored.isEmpty || !ignored.contains(groupID([visibleID])) else { continue }
            let samples = Dictionary(grouping: points) { CGPoint(x: floor($0.x / gap), y: floor($0.y / gap)) }
            pending.append(Mark(index: index, samples: samples, strokeID: strokeID, visibleID: visibleID))
        }

        return try groups(pending).compactMap { group in
            let id = groupID(group.map(\.visibleID))
            guard !ignored.contains(id) else { return nil }
            let copy = try InkAttachment.copy(validatedStrokes: group.map { strokes[$0.index] },
                                              page: page, geometry: ink.geometry)
            return InkCandidate(id: id, revision: ink.revision, strokeIDs: group.map(\.strokeID), copy: copy)
        }
    }

    // 只采样蒙版可见区间，包含每段端点。投影到原页的间隔至多 2 pt。
    private static func visiblePath(_ stroke: PKStroke, ranges: [ClosedRange<CGFloat>],
                                    geometry: PageGeometry) -> [CGPoint]? {
        let projection = stroke.transform.concatenating(geometry.canvasToPage)
        let scale = hypot(hypot(projection.a, projection.b), hypot(projection.c, projection.d))
        guard scale.isFinite, scale > 0, !stroke.path.isEmpty, !ranges.isEmpty else { return nil }
        var points: [CGPoint] = []
        for range in ranges {
            points.append(stroke.path.interpolatedLocation(at: range.lowerBound).applying(projection))
            guard range.lowerBound != range.upperBound else { continue }
            for point in stroke.path.interpolatedPoints(in: range, by: .distance(2 / scale)) {
                points.append(point.location.applying(projection))
            }
            points.append(stroke.path.interpolatedLocation(at: range.upperBound).applying(projection))
        }
        return points.allSatisfy { geometry.crop.contains($0) } ? points : nil
    }

    // 距离以 PDF 点为单位，允许同一字内或字间约一个小字的间隔。
    private static let gap: CGFloat = 12
    private typealias Grid = [CGPoint: [Int: [CGPoint]]]

    private struct Mark {
        let index: Int
        let samples: [CGPoint: [CGPoint]]
        let strokeID: String
        let visibleID: String

        // 只比较本格及周围八格内的可见点，避免长斜线的外框误收远处的字。
        func neighbors(in grid: Grid) -> Set<Int> {
            var matches = Set<Int>()
            for (cell, points) in samples {
                for dx in -1...1 {
                    for dy in -1...1 {
                        let other = CGPoint(x: cell.x + CGFloat(dx), y: cell.y + CGFloat(dy))
                        guard let nearby = grid[other] else { continue }
                        for (i, candidates) in nearby where !matches.contains(i) {
                            if points.contains(where: { a in
                                candidates.contains { b in hypot(a.x - b.x, a.y - b.y) <= gap }
                            }) { matches.insert(i) }
                        }
                    }
                }
            }
            return matches
        }
    }

    private static func groups(_ marks: [Mark]) -> [[Mark]] {
        var grid = Grid()
        for (i, mark) in marks.enumerated() {
            for (cell, points) in mark.samples { grid[cell, default: [:]][i] = points }
        }

        // 入组即从索引移除，避免密集书写反复扫描已连通的笔画。
        var visited = Set<Int>()
        func take(_ i: Int) {
            visited.insert(i)
            for cell in marks[i].samples.keys { grid[cell]?[i] = nil }
        }

        var groups: [[Mark]] = []
        for start in marks.indices where !visited.contains(start) {
            take(start)
            var queue = [start]
            var next = 0
            while next < queue.count {
                let neighbors = marks[queue[next]].neighbors(in: grid)
                neighbors.forEach(take)
                queue.append(contentsOf: neighbors)
                next += 1
            }
            groups.append(queue.sorted().map { marks[$0] })
        }
        return groups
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
