import SwiftUI

/// 连线按画布坐标绘制，节点保留独立的文字和辅助功能动作。
struct ChapterMapNodes: View {
    let scene: ChapterMapScene
    let review: ChapterMapReview
    let layout: ChapterMapLayout
    let viewport: ChapterMapViewport
    let dragging: Bool
    var guide: OutputGuide?
    var selected: UUID?
    let perform: (ChapterMapIntent) -> Void
    @Environment(\.colorScheme) private var scheme

    private var style: ChapterMapStyle { .init(guided: guide != nil, scheme: scheme) }
    private var paper: Color { style.paper }
    private var level: ChapterMapPresentation { .init(scale: viewport.scale) }
    private var visible: CGRect {
        CGRect(origin: viewport.canvasPoint(.zero), size: viewport.canvasDelta(viewport.size))
    }

    var body: some View {
        let area = visible
        let tones = style.branches(in: scene.map)
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                if style.guided { drawDots(&context, size: size) }
                let origin = viewport.screenPoint(.zero)
                context.translateBy(x: origin.x, y: origin.y)
                context.scaleBy(x: viewport.scale, y: viewport.scale)
                draw(&context, tones: tones)
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
            .accessibilityHidden(true)
            if layout.topic.intersects(area) {
                MapChapterHeading(title: scene.map.title, style: style, level: level)
                    .frame(width: layout.topic.width, height: layout.topic.height)
                    .clipped()
                    .projected(layout.topic, through: viewport)
            }
            ForEach(layout.branches, id: \.to) { branch in
                let node = branch.to
                if let rect = layout.frames[node], rect.intersects(area) {
                    part(branch, frame: rect, tones: tones)
                        .frame(width: rect.width, height: rect.height)
                        .clipped()
                        .projected(rect, through: viewport)
                }
            }
            if !dragging {
                ForEach(layout.relations) { link in
                    if link.label.intersects(area) {
                        MapRelationCaption(link: link, mark: style.relation(link, level: level),
                                           style: style, level: level)
                            .mapAction("map.relation") { perform(.select(.relation(link.id))) }
                            .accessibilityLabel(review.relationLabel(link, guide: guide))
                            .projected(link.label, through: viewport)
                    }
                }
            }
        }
        .frame(width: viewport.size.width, height: viewport.size.height)
        .background(style.canvas)
        .clipped()
    }

    private typealias Tones = [ChapterMap.SectionKey: ChapterMapStyle.Branch]

    @ViewBuilder private func part(_ branch: ChapterMapLayout.Branch, frame: CGRect, tones: Tones) -> some View {
        let node = branch.to
        switch node {
        case .section(let key):
            if let section = scene.sections[key], let tone = tones[key] {
                let trailing = style.guided && !level.structureOnly
                    && branch.stroke.currentPoint == CGPoint(x: frame.maxX, y: frame.midY)
                HStack(spacing: 0) {
                    disclosure(node, ink: style.guided ? tone.line : tone.ink, size: 19)
                    MapSectionHeading(section: section, scene: scene, style: style, tone: tone,
                                      level: level, trailingLead: trailing)
                        .nodeAction("map.section", node, in: scene, perform: perform)
                }
                .padding(.trailing, trailing ? 0 : 16)
                .frame(maxHeight: .infinity)
                .foregroundStyle(style.title)
                .background {
                    if !style.guided { Capsule().fill(tone.line.opacity(0.15)) }
                }
            }
        case .group(let id):
            if let group = scene.groups[id] {
                HStack(spacing: 0) {
                    disclosure(node, ink: tones[id.section]?.ink ?? style.secondary, size: 15)
                    MapGroupHeading(group: group, summary: scene.summaries[id], style: style, level: level)
                        .nodeAction("map.group", node, in: scene, perform: perform)
                }
                .padding(.trailing, 12)
                .frame(maxHeight: .infinity)
                .foregroundStyle(style.title)
            }
        case .card(let id):
            if let card = scene.map[id] {
                if let guide {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("第 \(card.source.page.index + 1) 页", systemImage: card.original.attachments.isEmpty
                              ? (card.original.acceptedSupplement == nil ? "bookmark" : "sparkles") : "pencil.line")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                        Text(guide.clue(id)).font(.system(size: level.structureOnly ? 26 : 19, weight: .semibold))
                            .lineLimit(3)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(selected == id ? Color.accentColor.opacity(0.11) : paper, in: .rect(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .stroke(selected == id ? Color.accentColor : .secondary.opacity(0.25),
                                lineWidth: selected == id ? 4 : 1))
                    .nodeAction("output.clue", node, in: scene, perform: perform)
                    .accessibilityLabel(guide.spokenClue(id))
                    .accessibilityAddTraits(selected == id ? .isSelected : [])
                } else {
                    MapCardFace(card: card, paper: paper, level: level,
                                headerLabel: review.cardHeaderLabel(card, level: level))
                        .nodeAction("map.card", node, in: scene, perform: perform)
                }
            }
        }
    }

    @ViewBuilder private func disclosure(_ node: ChapterMap.Node, ink: Color, size: CGFloat) -> some View {
        if let open = scene.expanded[node] {
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(.system(size: level.structureOnly ? max(22, size) : size, weight: .bold))
                .foregroundStyle(ink)
                .frame(width: 48, height: 48)
                .mapAction(open ? "map.collapse" : "map.expand") { perform(.toggle(node, !open)) }
                .accessibilityLabel(scene.disclosureLabel(node))
        } else {
            Spacer().frame(width: 20)
        }
    }

    // 点纸固定在视口上，缩到全章也只绘制当前窗口的点。
    private func drawDots(_ context: inout GraphicsContext, size: CGSize) {
        var dots = Path()
        for x in stride(from: 8, to: size.width, by: 16) {
            for y in stride(from: 8, to: size.height, by: 16) {
                dots.addEllipse(in: CGRect(x: x, y: y, width: 1.1, height: 1.1))
            }
        }
        context.fill(dots, with: .color(style.pencil.opacity(0.22)))
    }

    private func draw(_ context: inout GraphicsContext, tones: Tones) {
        for branch in layout.branches.reversed() {
            let key: ChapterMap.SectionKey?
            switch branch.to {
            case .section(let section): key = section
            case .group(let id): key = id.section
            case .card(let id): key = scene.map[id]?.groupID.section
            }
            let tone = key.flatMap { tones[$0] }
            let ink = (branch.from == nil ? tone?.trunk : tone?.line) ?? style.secondary
            let width: CGFloat = branch.from == nil ? 2 : 1.3
            let stroke = branch.stroke
            context.stroke(Path(stroke), with: .color(ink),
                           style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
            // 无框分组用实际接点收尾，拖动后也跟随原来的边。
            func anchor(_ p: CGPoint) -> Path {
                Path(ellipseIn: CGRect(x: p.x - 2.25, y: p.y - 2.25, width: 4.5, height: 4.5))
            }
            if case .group = branch.to { context.fill(anchor(stroke.currentPoint), with: .color(ink)) }
            if case .group = branch.from, let start = branch.points.first {
                context.fill(anchor(start), with: .color(ink))
            }
        }
        for link in layout.relations {
            let mark = style.relation(link, level: level)
            var path = Path()
            path.addLines(link.points)
            // 语义关系和章节主干共用走廊时，用窄底线分开交叉处。
            context.stroke(path, with: .color(style.canvas), style: .init(lineWidth: 4.5, lineJoin: .round))
            context.stroke(path, with: .color(mark.ink), style: mark.line)
            guard let start = link.points.first, let next = link.points.dropFirst().first,
                  let end = link.points.last, let prior = link.points.dropLast().last else { continue }
            draw(mark.start, at: start, toward: next, ink: mark.ink, in: &context)
            draw(mark.end, at: end, toward: prior, ink: mark.ink, in: &context)
        }
    }

    private func draw(_ marker: ChapterMapStyle.Relation.Marker, at point: CGPoint, toward other: CGPoint,
                      ink: Color, in context: inout GraphicsContext) {
        let angle = atan2(other.y - point.y, other.x - point.x)
        switch marker {
        case .dot:
            let center = CGPoint(x: point.x + 2 * cos(angle), y: point.y + 2 * sin(angle))
            let dot = Path(ellipseIn: CGRect(x: center.x - 3.6, y: center.y - 3.6, width: 7.2, height: 7.2))
            context.fill(dot, with: .color(ink))
        case .arrow:
            var arrow = Path()
            arrow.move(to: CGPoint(x: point.x + 9 * cos(angle - 0.55), y: point.y + 9 * sin(angle - 0.55)))
            arrow.addLine(to: point)
            arrow.addLine(to: CGPoint(x: point.x + 9 * cos(angle + 0.55), y: point.y + 9 * sin(angle + 0.55)))
            context.stroke(arrow, with: .color(ink), style: .init(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
        }
    }
}

private extension View {
    func projected(_ rect: CGRect, through viewport: ChapterMapViewport) -> some View {
        scaleEffect(viewport.scale)
            .position(viewport.screenPoint(CGPoint(x: rect.midX, y: rect.midY)))
    }

    func nodeAction(_ id: String, _ node: ChapterMap.Node, in scene: ChapterMapScene,
                    perform: @escaping (ChapterMapIntent) -> Void) -> some View {
        mapAction(id) { perform(.select(.node(node))) }
            .accessibilityActions {
                ForEach(ChapterMapScene.Direction.allCases, id: \.self) { direction in
                    if let intent = scene.nudge(node, direction) {
                        Button(direction.rawValue) { perform(intent) }
                    }
                }
            }
    }

    func mapAction(_ id: String, action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(id)
            .accessibilityAction { action() }
    }
}

private struct MapCardFace: View {
    let card: ChapterMap.Card
    let paper: Color
    let level: ChapterMapPresentation
    let headerLabel: String

    private var tint: Color {
        switch card.original.displayHighlight {
        case .yellow: .yellow
        case .pink: .pink
        case .green: .green
        case .blue: .blue
        case .aurora: .purple
        case nil: .teal
        }
    }

    var body: some View {
        if level.structureOnly {
            VStack(spacing: 6) {
                let icon = card.source.text == nil ? "pencil.line" : (card.original.acceptedSupplement == nil ? "text.quote" : "sparkles")
                Image(systemName: icon).font(.system(size: min(level.sectionFont, 40)))
                if level.showCardTitles {
                    Text(card.canvasTitle).font(.system(size: level.sectionFont * 0.85, weight: .medium)).lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(0.28))
            .background(paper)
            .clipShape(.rect(cornerRadius: 15))
            .accessibilityLabel(headerLabel)
        } else {
            detail
        }
    }

    private var detail: some View {
        let original = card.original
        let supplement = original.acceptedSupplement
        let title = original.customTitle ?? supplement?.title
        let handwritten = card.source.text == nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: handwritten ? "pencil.line" : "text.quote")
                Text(supplement == nil ? (handwritten ? "我的手写" : "原书摘录") : "AI 补充 · 已采纳")
                Spacer(minLength: 2)
                Text("第 \(card.source.page.index + 1) 页")
                    .accessibilityLabel(headerLabel)
            }
            .font(.system(size: 14, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 32)
            .background(tint.opacity(0.22))

            VStack(alignment: .leading, spacing: 5) {
                if let title {
                    Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                }
                if let quote = card.source.text?.quote, title != quote {
                    Text(quote)
                        .font(.system(size: 16))
                        .lineLimit(title != nil && original.note != nil ? 1 : (title == nil && original.note == nil ? 3 : 2))
                }
                if let note = original.note {
                    Text("备注 · \(note)").font(.system(size: 14)).lineLimit(1)
                        .foregroundStyle(.secondary).layoutPriority(1)
                }
                if handwritten {
                    Text(original.attachments.first?.recognizedText.map { "手写识别 · \($0)" } ?? "点开查看原迹")
                        .font(.system(size: 15)).foregroundStyle(.secondary).lineLimit(original.note == nil ? 2 : 1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if card.groupingNeedsReview { Text("待核对").foregroundStyle(.orange) }
                    if !card.entry.attachmentIDs.isEmpty {
                        Label("\(card.entry.attachmentIDs.count)", systemImage: "pencil.tip")
                    }
                    if !card.entry.messages.isEmpty {
                        Label("\(card.entry.messages.count) 条", systemImage: "bubble.left")
                    }
                    if !card.entry.unansweredIDs.isEmpty { Text("未答") }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                }
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(paper)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.26)))
    }
}
