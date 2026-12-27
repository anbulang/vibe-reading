import Foundation

/// 坐标单位为画布点。主题、节点和关系标签可命中，容器只绘制背景。
struct ChapterMapLayout: Sendable {
    typealias Node = ChapterMap.Node
    struct Branch: Sendable {
        let from: Node?
        let to: Node
        let points: [CGPoint]
        var shape: Shape = .rounded

        // 初始分支沿水平和竖直留白走线。对移动后的斜段用包围框保守判断。
        fileprivate mutating func blocked(by obstacles: [CGRect], source: CGRect, target: CGRect) -> Bool {
            for (a, b) in zip(points, points.dropFirst()) {
                let span = CGRect(x: min(a.x, b.x) - 1, y: min(a.y, b.y) - 1,
                                  width: abs(a.x - b.x) + 2, height: abs(a.y - b.y) + 2)
                // 折线能过而内侧空间不足时，保留原折线。与已有避障共用一次扫描。
                let room = span.insetBy(dx: -Self.cornerInset, dy: -Self.cornerInset)
                for box in obstacles where room.intersects(box) && box != source && box != target {
                    shape = .polyline
                    if span.intersects(box) { return true }
                }
            }
            return false
        }
    }
    struct Relation: Identifiable, Sendable {
        let id: OrganizationRelation.Key
        let from, to: UUID
        let origin: ChapterMap.Relation.Origin
        var kind: OrganizationRelation.Kind { id.kind }
        var name: String { kind.name }
        var directed: Bool { kind != .contrast }
        let label: CGRect
        let points: [CGPoint]
    }
    private(set) var bounds = CGRect.zero
    private(set) var topic = CGRect.zero
    private(set) var frames: [Node: CGRect] = [:]
    private(set) var containers: [Node: CGRect] = [:]
    private(set) var branches: [Branch] = []
    private(set) var relations: [Relation] = []

    init(map: ChapterMap) {
        self.init(map: map, offsets: map.offsets, preview: false)
    }

    /// 相对手势起点的画布位移。预览只更新临时线，不绘制或命中标签，松手后重排完整路径。
    init(map: ChapterMap, dragging node: Node, by delta: CGSize) {
        var offsets = map.offsets
        let initial = offsets[node] ?? .zero
        let sum = CGSize(width: initial.width + delta.width, height: initial.height + delta.height)
        if ChapterMapEdits.validOffset(sum) { offsets[node] = sum }
        self.init(map: map, offsets: offsets, preview: true)
    }

    private init(map: ChapterMap, offsets: [Node: CGSize], preview: Bool) {
        let roots = Tile.sections(in: map)
        topic = CGRect(x: -144, y: 0, width: 288, height: 76)
        bounds = topic
        // 先放左、右两支，其余按书中顺序进入较短的一列。中间留出主干和语义标签。
        var left = topic.maxY + 52, right = left
        var firstRow: [Int] = []
        for root in roots {
            if firstRow.count < 2 { firstRow.append(branches.count) }
            let x: CGFloat
            let y = min(left, right)
            if roots.count == 1 {
                x = -root.size.width / 2
            } else if left <= right {
                x = -56 - root.size.width
                left += root.size.height + 26
            } else {
                x = 56
                right += root.size.height + 26
            }
            let rect = place(root, at: CGPoint(x: x, y: y), parent: nil, offsets: offsets)
            bounds = bounds.union(rect)
        }
        // 拖动时不跑网格，未经检查的转角暂用原折线，首排仍单独检查实际通道。
        if preview {
            for index in branches.indices { branches[index].shape = .polyline }
        }
        connect(map.relations, moved: !offsets.isEmpty, preview: preview)
        // 首排按原小节身份确定，折叠及临时拖动后的实际位置决定是否还有直达空间。
        for index in firstRow {
            guard let header = frames[branches[index].to] else { continue }
            branches[index].connectHeader(header, to: topic, frames: frames, relations: relations)
        }
        bounds = bounds.insetBy(dx: -24, dy: -24)
    }

    /// 放置时才应用累计位移，不让一次拖动重新排布相邻分支。
    private mutating func place(_ tile: Tile, at base: CGPoint, parent: Node?,
                                offsets: [Node: CGSize]) -> CGRect {
        let node = tile.node
        let delta = offsets[node].flatMap { ChapterMapEdits.validOffset($0) ? $0 : nil } ?? .zero
        let origin = CGPoint(x: base.x + delta.width, y: base.y + delta.height)
        let frame = tile.header.offsetBy(dx: origin.x, dy: origin.y)
        frames[node] = frame
        let source = parent.flatMap { frames[$0] } ?? topic
        let start = CGPoint(x: source.midX, y: source.maxY)
        var path = [start]
        if parent == nil {
            if abs(frame.midX - start.x) < frame.width / 2 {
                path.append(CGPoint(x: frame.midX, y: frame.minY))
            } else {
                path.append(CGPoint(x: start.x, y: frame.midY))
                path.append(CGPoint(x: frame.midX < start.x ? frame.maxX : frame.minX, y: frame.midY))
            }
        } else {
            let rail = origin.x - 10
            path += [CGPoint(x: start.x, y: start.y + 10), CGPoint(x: rail, y: start.y + 10),
                     CGPoint(x: rail, y: frame.midY), CGPoint(x: frame.minX, y: frame.midY)]
        }
        branches.append(Branch(from: parent, to: node, points: path))
        if case .card = node { return frame }
        var content = frame
        for (child, point) in tile.children {
            let childBase = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
            content = content.union(place(child, at: childBase, parent: node, offsets: offsets))
        }
        let rect = content.insetBy(dx: -Tile.padding, dy: -Tile.padding)
        containers[node] = rect
        return rect
    }

    private mutating func connect(_ links: [ChapterMap.Relation], moved: Bool, preview: Bool) {
        guard !links.isEmpty || (moved && !preview) else { return }
        var occupied = [topic] + frames.values
        var visible: [(link: ChapterMap.Relation, from: CGRect, to: CGRect, label: CGRect)] = []
        for link in links {
            guard let a = frames[.card(link.from)], let b = frames[.card(link.to)] else { continue }
            let label = Relation.label(between: a, and: b, avoiding: preview ? [] : occupied)
            visible.append((link, a, b, label))
            bounds = bounds.union(label)
            occupied.append(label)
        }
        // 先确定标签，再让受阻分支和语义线共用一张网格。自动排版的分支只需检查标签。
        let blockers = moved ? occupied : visible.map { $0.label }
        var blocked: [(Int, CGRect, CGRect)] = []
        if !preview && !blockers.isEmpty {
            for index in branches.indices {
                let branch = branches[index]
                let source = branch.from.flatMap { frames[$0] } ?? topic
                guard let target = frames[branch.to],
                      branches[index].blocked(by: blockers, source: source, target: target) else { continue }
                blocked.append((index, source, target))
            }
        }
        let searches = visible.count * 2 + blocked.count
        let routing = preview ? nil : ChapterMapRouting(obstacles: occupied, searches: searches)
        for (index, source, target) in blocked {
            guard let points = routing?.path(from: source, to: target) else { continue }
            let branch = branches[index]
            branches[index] = Branch(from: branch.from, to: branch.to, points: points)
        }
        for (link, a, b, label) in visible {
            let center = CGPoint(x: label.midX, y: label.midY)
            func end(_ card: CGRect) -> [CGPoint] {
                routing?.path(from: card, to: label) ?? Relation.end(from: card, toward: center)
            }
            let points = end(a) + [center] + end(b).reversed()
            relations.append(Relation(id: link.id, from: link.from, to: link.to, origin: link.origin,
                                      label: label, points: points))
        }
    }
}

private extension ChapterMapLayout {
    /// 自叶向上量出完整子树，再按局部坐标排布。子树尺寸不包含读者手动位移。
    struct Tile {
        static let padding: CGFloat = 16
        let node: Node
        let header: CGRect
        let size: CGSize
        private(set) var children: [(Tile, CGPoint)] = []

        static func sections(in map: ChapterMap) -> [Tile] {
            let sections = Dictionary(grouping: map.sections, by: \.parentID)
            let groups = Dictionary(grouping: map.groups, by: \.id.section)
            func branch(_ section: ChapterMap.Section) -> Tile {
                var contents: [Tile] = []
                if section.expanded {
                    for group in groups[section.key] ?? [] {
                        let cards = group.expanded ? group.cardIDs.map { Tile(node: .card($0)) } : []
                        contents.append(Tile(node: .group(group.id), contents: cards))
                    }
                    contents += (sections[section.id] ?? []).map(branch)
                }
                return Tile(node: .section(section.key), contents: contents)
            }
            return (sections[nil] ?? []).map(branch)
        }

        init(node: Node, contents: [Tile] = []) {
            self.node = node
            let height: CGFloat
            let columns: Int
            switch node {
            case .card:
                size = CGSize(width: 264, height: 152)
                header = CGRect(origin: .zero, size: size)
                return
            case .section:
                height = 64
                columns = contents.count > 1 ? 2 : 1
            case .group(let id):
                if case .ai = id.kind { height = 108 } else { height = 52 }
                columns = max(1, Int((CGFloat(contents.count) / 2).squareRoot().rounded(.up)))
            }
            // 子节宽高不同，每列只为本列最宽的分支留位。卡片等高，按行排列。
            let inset = Self.padding
            var bottom = Array(repeating: inset + height, count: columns)
            var widths = Array(repeating: CGFloat.zero, count: columns)
            var placement: [(Int, CGFloat)] = []
            for (index, child) in contents.enumerated() {
                let column: Int
                if case .section = node, columns == 2 {
                    column = bottom[0] <= bottom[1] ? 0 : 1
                } else {
                    column = index % columns
                }
                placement.append((column, bottom[column] + 24))
                bottom[column] += 24 + child.size.height
                widths[column] = max(widths[column], child.size.width)
            }
            var starts: [CGFloat] = []
            var width: CGFloat = 0
            for columnWidth in widths {
                if !starts.isEmpty { width += 32 }
                starts.append(inset + width)
                width += columnWidth
            }
            width = max(264, width)
            for (child, (column, y)) in zip(contents, placement) {
                children.append((child, CGPoint(x: starts[column], y: y)))
            }
            header = CGRect(x: inset, y: inset, width: width, height: height)
            size = CGSize(width: width + 2 * inset, height: (bottom.max() ?? 0) + inset)
        }
    }
}

private extension ChapterMapLayout.Relation {
    /// 在两端之间就近找空位。每一行把候选框向两侧推至障碍边缘，
    /// 避免大量交叉关系时反复按像素搜索，移到画布外的标签也会计入 bounds。
    static func label(between a: CGRect, and b: CGRect, avoiding occupied: [CGRect]) -> CGRect {
        let midX = (a.midX + b.midX) / 2
        let midY = (a.midY + b.midY) / 2
        var best = CGRect.null
        var distance = CGFloat.infinity
        for dy: CGFloat in [0, -52, 52, -104, 104, -156, 156] where abs(dy) < distance {
            let y = midY + dy
            let row = occupied.filter { $0.minY < y + 30 && $0.maxY > y - 30 }
            var right = midX, left = midX
            for box in row.sorted(by: { $0.minX < $1.minX }) where box.minX < right + 52 {
                right = max(right, box.maxX + 52)
            }
            for box in row.sorted(by: { $0.maxX > $1.maxX }) where box.maxX > left - 52 {
                left = min(left, box.minX - 52)
            }
            let x = right - midX <= midX - left ? right : left
            let cost = hypot(x - midX, dy)
            if cost < distance {
                best = CGRect(x: x - 44, y: y - 22, width: 88, height: 44)
                distance = cost
            }
        }
        return best
    }

    /// 临时预览或网格不可用时，仍保留可辨别方向的边缘端点。
    static func end(from card: CGRect, toward p: CGPoint) -> [CGPoint] {
        if p.x < card.minX || p.x > card.maxX {
            let right = p.x > card.maxX
            let x = right ? card.maxX : card.minX
            let y = min(card.maxY - 16, max(card.minY + 16, p.y))
            return [CGPoint(x: x, y: y), CGPoint(x: x + (right ? 16 : -16), y: y)]
        }
        let below = p.y > card.maxY
        let x = min(card.maxX - 16, max(card.minX + 16, p.x))
        let y = below ? card.maxY : card.minY
        return [CGPoint(x: x, y: y), CGPoint(x: x, y: y + (below ? 16 : -16))]
    }
}
