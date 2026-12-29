import PencilKit

struct OutputInkDelivery {
    private(set) var writing = false
    private var earlierMissing = 0
    private var currentMissing = false
    var ready: Bool { !writing && earlierMissing == 0 && !currentMissing }

    mutating func begin(eraser: Bool) {
        if currentMissing { earlierMissing += 1 }
        currentMissing = !eraser
        writing = true
    }

    // PencilKit 可以一次交回多笔，也可以在下一次落笔后才交回上一笔。
    mutating func capture(added: Int) {
        guard added > 0 else { return }
        if added > earlierMissing { currentMissing = false }
        earlierMissing = max(0, earlierMissing - added)
    }

    mutating func end() { writing = false }

    mutating func cancel() {
        writing = false
        currentMissing = false
    }
}


struct OutputInkIndex {
    private struct Stamp: Hashable {
        let seed: UInt32
        let date: Date
        init(_ stroke: PKStroke) {
            seed = stroke.randomSeed
            date = stroke.path.creationDate
        }
    }

    private var lookup: [Stamp: [UUID]] = [:]
    private var objects: [UUID: PKStroke] = [:]

    // 两份新建的 PKDrawing 即使包着同一笔也不相等。先走路径引用快路，重开和撤销后再核对采样。
    private static func sameStroke(_ a: PKStroke, _ b: PKStroke) -> Bool {
        guard a.transform == b.transform, a.ink.inkType == b.ink.inkType, a.ink.color == b.ink.color,
              a.mask?.cgPath == b.mask?.cgPath, a.path.count == b.path.count else { return false }
        if (a.path as PKStrokePathReference) === (b.path as PKStrokePathReference) { return true }
        return zip(a.path, b.path).allSatisfy { x, y in
            x.location == y.location && x.timeOffset == y.timeOffset && x.size == y.size &&
            x.opacity == y.opacity && x.force == y.force && x.altitude == y.altitude &&
            x.azimuth == y.azimuth && x.secondaryScale == y.secondaryScale
        }
    }

    mutating func identifiers(for drawing: PKDrawing, existing: [UUID], data: inout [UUID: Data]) -> [UUID] {
        if objects.isEmpty {
            for id in existing {
                guard let bytes = data[id], let item = try? PKDrawing(data: bytes).strokes.first else { continue }
                objects[id] = item
                lookup[Stamp(item), default: []].append(id)
            }
        }
        var used = Set<UUID>()
        return drawing.strokes.map { stroke in
            let stamp = Stamp(stroke)
            if let found = lookup[stamp]?.first(where: { id in
                guard !used.contains(id), let old = objects[id] else { return false }
                return Self.sameStroke(old, stroke)
            }) {
                used.insert(found)
                return found
            }
            let id = UUID()
            data[id] = PKDrawing(strokes: [stroke]).dataRepresentation()
            lookup[stamp, default: []].append(id)
            objects[id] = stroke
            used.insert(id)
            return id
        }
    }
}

extension OutputArchive {
    func drawing(for board: OutputBoard) throws -> PKDrawing {
        let strokes = try board.ink.map { id -> PKStroke in
            guard let data = ink[id] else { throw LibraryError.damaged }
            let drawing = try PKDrawing(data: data)
            guard drawing.strokes.count == 1, let first = drawing.strokes.first else { throw LibraryError.damaged }
            return first
        }
        return PKDrawing(strokes: strokes)
    }
}
