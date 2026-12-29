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

    private var paper: Color { scheme == .dark ? Color(white: 0.15) : .white }
    private var level: ChapterMapPresentation { .init(scale: viewport.scale) }
    private var visible: CGRect {
        CGRect(origin: viewport.canvasPoint(.zero), size: viewport.canvasDelta(viewport.size))
    }

    var body: some View {
        let area = visible
        let tones = Dictionary(uniqueKeysWithValues: scene.map.sections.enumerated().map {
            ($0.element.key, [Color.orange, .blue, .green, .purple, .teal][$0.offset % 5])
        })
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                let origin = viewport.screenPoint(.zero)
                context.translateBy(x: origin.x, y: origin.y)
                context.scaleBy(x: viewport.scale, y: viewport.scale)
                draw(&context, tones: tones)
            }
            .accessibilityHidden(true)
            if layout.topic.intersects(area) {
                Text(scene.map.title)
                    .font(.system(size: level.structureOnly ? level.sectionFont : 23, weight: .bold))
                    .lineLimit(level.structureOnly ? 1 : 2).multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .frame(width: layout.topic.width, height: layout.topic.height)
                    .background(paper, in: .rect(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(.blue, lineWidth: 2))
                    .projected(layout.topic, through: viewport)
            }
            ForEach(layout.branches, id: \.to) { branch in
                let node = branch.to
                if let rect = layout.frames[node], rect.intersects(area) {
                    part(node, tones: tones)
                        .frame(width: rect.width, height: rect.height)
                        .clipped()
                        .projected(rect, through: viewport)
                }
            }
            if !dragging {
                ForEach(layout.relations) { link in
                    if link.label.intersects(area) {
                        VStack(spacing: 1) {
                            if level.structureOnly {
                                Text("\(level.relationOrigin(link.origin)) \(link.name)")
                                    .font(.system(size: 22, weight: .bold))
                                    .lineLimit(1).minimumScaleFactor(0.75)
                            } else {
                                Text(link.name).font(.system(size: 16, weight: .bold))
                                Text(link.origin.mapLabel).font(.system(size: 12, weight: .medium))
                            }
                        }
                        .foregroundStyle(link.origin.labelInk(scheme))
                        .frame(width: link.label.width, height: link.label.height)
                        .background(paper, in: .rect(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(link.origin.tone.opacity(0.65)))
                        .mapAction("map.relation") { perform(.select(.relation(link.id))) }
                        .accessibilityLabel(guide.map {
                            "\($0.spokenClue(link.from))，\(link.kind.reading)，\($0.spokenClue(link.to))"
                        } ?? review.relationLabel(link))
                        .projected(link.label, through: viewport)
                    }
                }
            }
        }
        .frame(width: viewport.size.width, height: viewport.size.height)
        .clipped()
    }

    @ViewBuilder private func part(_ node: ChapterMap.Node, tones: [ChapterMap.SectionKey: Color]) -> some View {
        switch node {
        case .section(let key):
            if let section = scene.sections[key] {
                HStack(spacing: 0) {
                    disclosure(node)
                    if level.structureOnly {
                        compactHeader(section.title, count: level.counts(section, in: scene), section: true)
                            .nodeAction("map.section", node, in: scene, perform: perform)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title).font(.system(size: 19, weight: .bold)).lineLimit(1)
                            HStack(spacing: 6) {
                                Text(Chapter(title: "", pages: key.source.pages).pageLabel)
                                if !section.expanded, let count = scene.descendants[section.id] { Text("含 \(count) 节") }
                                if section.cardCount > 0 { Text("· \(section.cardCount) 张卡") }
                                if key.source.needsReview { Text("待核对").foregroundStyle(.orange) }
                                if let count = scene.supplements[section.id]?.count {
                                    Text("AI 补充 \(count)").foregroundStyle(ChapterMap.Relation.Origin.manual.labelInk(scheme))
                                }
                            }.font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .nodeAction("map.section", node, in: scene, perform: perform)
                    }
                }
                .padding(.trailing, 8)
                .frame(maxHeight: .infinity)
                .background(tones[key, default: .blue].opacity(0.10), in: .rect(cornerRadius: 12))
            }
        case .group(let id):
            if let group = scene.groups[id] {
                let summary = scene.summaries[id].flatMap { $0.text != nil ? $0 : nil }
                let title = group.canvasTitle
                HStack(spacing: 0) {
                    disclosure(node)
                    if level.structureOnly {
                        compactHeader((group.isAITopic ? "AI · " : "") + title, count: "\(group.cardIDs.count) 张", section: false)
                            .nodeAction("map.group", node, in: scene, perform: perform)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                if group.isAITopic {
                                    Text(group.hasPersonalTitle ? "AI 主题 · 我的标题" : "AI 主题")
                                        .foregroundStyle(ChapterMap.Relation.Origin.suggested.labelInk(scheme))
                                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                                } else {
                                    Text(title).lineLimit(1).font(.system(size: 17, weight: .semibold))
                                }
                                Spacer(minLength: 0)
                                Text("\(group.cardIDs.count) 张").font(.system(size: 14)).foregroundStyle(.secondary)
                            }
                            if group.isAITopic {
                                Text(title).lineLimit(1).font(.system(size: 17, weight: .semibold))
                            }
                            if guide == nil, let text = summary?.text {
                                Text((summary?.needsReview == true ? "待核对 · " : "") + (summary?.decision == nil ? "AI 摘要 · \(text)" : "我的修订 · \(text)"))
                                    .font(.system(size: 15)).lineLimit(2)
                            } else if group.retained {
                                Text("保留的主题").font(.system(size: 14)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .nodeAction("map.group", node, in: scene, perform: perform)
                    }
                }
                .padding(.trailing, 12)
                .frame(maxHeight: .infinity)
                .background(paper.opacity(0.9), in: .rect(cornerRadius: 12))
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

    private func compactHeader(_ title: String, count: String, section: Bool) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 0)
            if !count.isEmpty { Text(count).layoutPriority(1) }
        }
        .font(.system(size: level.sectionFont * (section ? 1 : 0.75), weight: section ? .bold : .medium))
        .lineLimit(1)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func disclosure(_ node: ChapterMap.Node) -> some View {
        if let open = scene.expanded[node] {
            Image(systemName: open ? "minus.circle" : "plus.circle")
                .font(.system(size: 23)).foregroundStyle(.secondary)
                .frame(width: 48, height: 48)
                .mapAction(open ? "map.collapse" : "map.expand") { perform(.toggle(node, !open)) }
                .accessibilityLabel(scene.disclosureLabel(node))
        } else {
            Spacer().frame(width: 12)
        }
    }

    private func draw(_ context: inout GraphicsContext, tones: [ChapterMap.SectionKey: Color]) {
        for branch in layout.branches {
            let tone: Color
            switch branch.to {
            case .section(let key): tone = tones[key, default: .blue]
            case .group(let id): tone = tones[id.section, default: .blue]
            case .card(let id): tone = scene.map[id].flatMap { tones[$0.groupID.section] } ?? .blue
            }
            if let rect = layout.containers[branch.to] {
                let shape = Path(roundedRect: rect, cornerRadius: 22)
                context.fill(shape, with: .color(tone.opacity(0.065)))
                context.stroke(shape, with: .color(tone.opacity(0.38)), lineWidth: 1.25)
            }
            var path = Path()
            path.addLines(branch.points)
            context.stroke(path, with: .color(tone.opacity(branch.from == nil ? 0.58 : 0.44)),
                           style: .init(lineWidth: branch.from == nil ? 2 : 1.5, lineCap: .round, lineJoin: .round))
        }
        for link in layout.relations {
            var path = Path()
            path.addLines(link.points)
            // 语义关系和章节主干共用走廊时，用窄底线分开交叉处。
            context.stroke(path, with: .color(paper), style: .init(lineWidth: 5, lineJoin: .round))
            let ink = GraphicsContext.Shading.color(link.origin.tone)
            context.stroke(path, with: ink, style: .init(lineWidth: 2.5, lineCap: .round, lineJoin: .round,
                                                        dash: link.origin == .suggested ? [6, 6] : []))
            guard link.directed, let tip = link.points.last, let prior = link.points.dropLast().last else { continue }
            let angle = atan2(tip.y - prior.y, tip.x - prior.x)
            var arrow = Path()
            arrow.move(to: tip)
            for sign: CGFloat in [-1, 1] {
                let a = angle + sign * 0.5
                arrow.addLine(to: CGPoint(x: tip.x - 13 * cos(a), y: tip.y - 13 * sin(a)))
            }
            arrow.closeSubpath()
            context.fill(arrow, with: ink)
        }
    }
}

extension ChapterMap.Relation.Origin {
    fileprivate func labelInk(_ scheme: ColorScheme) -> Color {
        if scheme == .dark { return tone }
        switch self {
        case .suggested: return Color(red: 0.43, green: 0.18, blue: 0.68)
        case .accepted: return Color(red: 0.03, green: 0.29, blue: 0.73)
        case .manual: return Color(red: 0.00, green: 0.36, blue: 0.39)
        }
    }

    fileprivate var tone: Color {
        switch self {
        case .suggested: .purple
        case .accepted: .blue
        case .manual: .teal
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
