import Foundation

enum ChapterMapSelection: Hashable {
    case node(ChapterMap.Node)
    case relation(OrganizationRelation.Key)
    case summary(ChapterMap.GroupID)
    case supplement(UUID)
    case index
}

enum ChapterMapIntent: Equatable {
    case move(ChapterMap.Node, CGSize)
    case toggle(ChapterMap.Node, Bool)
    case select(ChapterMapSelection)
}

/// 一次快照只计算一次完整寻路。绘制、命中、辅助功能和临时展开共用这份结果。
struct ChapterMapScene: Sendable {
    let map: ChapterMap
    let layout: ChapterMapLayout
    let expanded: [ChapterMap.Node: Bool]
    let sections: [ChapterMap.SectionKey: ChapterMap.Section]
    let groups: [ChapterMap.GroupID: ChapterMap.Group]
    let summaries: [ChapterMap.GroupID: ChapterMap.Summary]
    let descendants: [String: Int]
    let supplements: [String: [OrganizationItem]]

    init(map: ChapterMap, temporary: [ChapterMap.Node: Bool] = [:]) {
        let map = map.previewing(temporary)
        self.map = map
        layout = ChapterMapLayout(map: map)
        sections = Dictionary(uniqueKeysWithValues: map.sections.map { ($0.key, $0) })
        groups = Dictionary(uniqueKeysWithValues: map.groups.map { ($0.id, $0) })
        summaries = Dictionary(map.summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        supplements = Dictionary(grouping: map.suggestions, by: \.sectionID)
        var counts: [String: Int] = [:]
        for section in map.sections.reversed() {
            if let parent = section.parentID {
                counts[parent, default: 0] += 1 + (counts[section.id] ?? 0)
            }
        }
        descendants = counts
        let populated = Set(map.groups.map(\.id.section))
        var states: [ChapterMap.Node: Bool] = [:]
        for section in map.sections where counts[section.id] != nil || populated.contains(section.key) {
            states[.section(section.key)] = section.expanded
        }
        for group in map.groups where !group.cardIDs.isEmpty { states[.group(group.id)] = group.expanded }
        expanded = states
    }

    enum Direction: String, CaseIterable {
        case left = "向左微调", right = "向右微调", up = "向上微调", down = "向下微调"
    }

    func nudge(_ node: ChapterMap.Node, _ direction: Direction) -> ChapterMapIntent? {
        guard map.canEdit, layout.frames[node] != nil else { return nil }
        var offset = map.offsets[node] ?? .zero
        switch direction {
        case .left: offset.width -= 16
        case .right: offset.width += 16
        case .up: offset.height -= 16
        case .down: offset.height += 16
        }
        return ChapterMapEdits.validOffset(offset) ? .move(node, offset) : nil
    }

    func disclosureLabel(_ node: ChapterMap.Node) -> String {
        guard let open = expanded[node] else { return "" }
        let action = open ? "在脑图中折叠" : "在脑图中展开"
        switch node {
        case .section(let key):
            return "\(action) · \(sections[key]?.title ?? key.source.title) · \(Chapter(title: "", pages: key.source.pages).pageLabel)"
        case .group(let id):
            let section = sections[id.section]?.title ?? id.section.source.title
            return "\(action) · \(section) · \(groups[id]?.canvasTitle ?? "")"
        case .card: return ""
        }
    }

    func hit(_ point: CGPoint) -> ChapterMapIntent? {
        if let link = layout.relations.last(where: { $0.label.contains(point) }) {
            return .select(.relation(link.id))
        }
        // 按绘制逆序命中，手动叠放时只响应最上层。
        for branch in layout.branches.reversed() {
            let node = branch.to
            guard let frame = layout.frames[node], frame.contains(point) else { continue }
            if let open = expanded[node], point.x < frame.minX + 48 { return .toggle(node, !open) }
            return .select(.node(node))
        }
        return nil
    }
}

struct ChapterMapInteraction {
    private(set) var viewport: ChapterMapViewport
    private(set) var preview: ChapterMapLayout?
    private var start: CGPoint?
    private var target: ChapterMapIntent?
    private var delta: CGSize?
    private var initial: ChapterMapViewport?
    private var pinchDistance: CGFloat?

    init(bounds: CGRect = .zero, size: CGSize = .zero) {
        viewport = ChapterMapViewport(bounds: bounds, size: size)
    }

    mutating func update(bounds: CGRect, size: CGSize) {
        cancel()
        viewport.update(bounds: bounds, size: size)
    }

    mutating func fit() {
        cancel()
        viewport.fit()
    }

    mutating func zoom(by factor: CGFloat) {
        cancel()
        let center = CGPoint(x: viewport.size.width / 2, y: viewport.size.height / 2)
        viewport.zoom(to: viewport.scale * factor, at: center)
    }

    mutating func focus(on point: CGPoint, scale: CGFloat) {
        cancel()
        viewport.focus(on: point, scale: scale)
    }

    mutating func readable(in scene: ChapterMapScene, preferredCardID: UUID? = nil) {
        let frame = preferredCardID.flatMap { scene.layout.frames[.card($0)] }
            ?? scene.map.cards.lazy.compactMap { scene.layout.frames[.card($0.id)] }.first
            ?? scene.layout.topic
        focus(on: CGPoint(x: frame.midX, y: frame.midY), scale: 1)
    }

    mutating func begin(at point: CGPoint, in scene: ChapterMapScene) {
        cancel()
        start = point
        initial = viewport
        target = scene.hit(viewport.canvasPoint(point))
    }

    mutating func move(to point: CGPoint, in scene: ChapterMapScene) {
        guard let start, let initial else { return }
        let distance = CGSize(width: point.x - start.x, height: point.y - start.y)
        guard delta != nil || hypot(distance.width, distance.height) >= 6 else { return }
        delta = initial.canvasDelta(distance)
        if case .select(.node(let node)) = target, scene.map.canEdit, let delta {
            preview = .init(map: scene.map, dragging: node, by: delta)
        } else {
            viewport = initial
            viewport.pan(by: distance)
        }
    }

    mutating func pinch(center: CGPoint, distance: CGFloat) {
        // 第二指一旦落下，整次触摸都归缩放，剩余一指也不能再选卡、提交或平移。
        if initial == nil { initial = viewport }
        start = nil
        target = nil
        delta = nil
        preview = nil
        guard distance > 0 else { return }
        if let old = pinchDistance { viewport.zoom(to: viewport.scale * distance / old, at: center) }
        pinchDistance = distance
    }

    mutating func end(in scene: ChapterMapScene) -> ChapterMapIntent? {
        defer { reset() }
        guard let delta else { return target }
        guard case .select(.node(let node)) = target, scene.map.canEdit else { return nil }
        let old = scene.map.offsets[node] ?? .zero
        return .move(node, CGSize(width: old.width + delta.width, height: old.height + delta.height))
    }

    mutating func cancel() {
        if let initial { viewport = initial }
        reset()
    }

    private mutating func reset() {
        start = nil
        target = nil
        delta = nil
        preview = nil
        initial = nil
        pinchDistance = nil
    }
}

/// 远看只留分支标题与数量，靠近后再增加原卡短标题、摘录与备注。各级共用布局与命中。
struct ChapterMapPresentation {
    let scale: CGFloat
    var structureOnly: Bool { scale < 0.50 }
    var showCardTitles: Bool { scale >= 0.28 }
    var sectionFont: CGFloat { min(48, max(22, 13 / max(scale, 0.01))) }

    func relationOrigin(_ origin: ChapterMap.Relation.Origin) -> String {
        guard structureOnly else { return origin.mapLabel }
        switch origin {
        case .manual: return "我"
        case .suggested: return "AI"
        case .accepted: return "AI✓"
        }
    }

    func counts(_ section: ChapterMap.Section, in scene: ChapterMapScene) -> String {
        var parts: [String] = []
        if !section.expanded, let count = scene.descendants[section.id] { parts.append("\(count) 节") }
        if section.cardCount > 0 { parts.append("\(section.cardCount) 张") }
        if scene.supplements[section.id] != nil { parts.append("AI 补充") }
        return parts.joined(separator: " · ")
    }
}

extension ChapterMap.Relation.Origin {
    var mapLabel: String {
        switch self {
        case .suggested: "AI 建议"
        case .accepted: "AI · 已采纳"
        case .manual: "我的关系"
        }
    }
}
