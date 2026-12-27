import SwiftUI

struct MapChapterHeading: View {
    let title: String
    let style: ChapterMapStyle
    let level: ChapterMapPresentation

    var body: some View {
        HStack(spacing: style.guided ? 9 : 14) {
            if style.guided {
                guideBook
            } else {
                Image(systemName: "book")
                    .font(.system(size: 33, weight: .medium))
                Rectangle().fill(.white.opacity(0.58)).frame(width: 1, height: 38)
            }
            Text(title)
                .font(.system(size: level.structureOnly ? min(39, level.sectionFont) : 28, weight: .bold))
                .lineLimit(level.structureOnly ? 1 : 2)
                .minimumScaleFactor(0.72)
                .multilineTextAlignment(.center)
                .background(alignment: .bottom) {
                    if style.guided { underline }
                }
        }
        .padding(.horizontal, style.guided ? 6 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(style.guided ? style.title : .white)
        .background {
            if !style.guided {
                Capsule().fill(LinearGradient(colors: [Color(red: 0.07, green: 0.39, blue: 0.42),
                                                      Color(red: 0.03, green: 0.25, blue: 0.30)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isHeader)
    }

    private var underline: some View {
        Canvas { context, size in
            var streak = Path()
            streak.move(to: .init(x: 0, y: 7))
            streak.addQuadCurve(to: .init(x: size.width, y: 2),
                                control: .init(x: size.width * 0.6, y: -4))
            streak.addLine(to: .init(x: size.width * 0.92, y: 4))
            streak.addLine(to: .init(x: size.width, y: 6))
            streak.addLine(to: .init(x: 2, y: 11))
            context.fill(streak, with: .color(style.pencil.opacity(0.23)))
        }
        .frame(height: 12)
        .padding(.horizontal, -4)
        .offset(y: 9)
    }

    private var guideBook: some View {
        Canvas { context, _ in
            var pages = Path()
            pages.move(to: .init(x: 33, y: 48))
            pages.addQuadCurve(to: .init(x: 4, y: 48), control: .init(x: 22, y: 41))
            pages.addLine(to: .init(x: 11, y: 18))
            pages.addQuadCurve(to: .init(x: 38, y: 17), control: .init(x: 26, y: 10))
            pages.addQuadCurve(to: .init(x: 64, y: 14), control: .init(x: 49, y: 8))
            pages.addLine(to: .init(x: 60, y: 44))
            pages.addQuadCurve(to: .init(x: 33, y: 48), control: .init(x: 45, y: 40))
            pages.addLine(to: .init(x: 38, y: 17))
            context.fill(pages.offsetBy(dx: -2, dy: 4), with: .color(style.pencil.opacity(0.26)))
            context.fill(pages, with: .color(style.paper))
            context.stroke(pages, with: .color(style.pencil), style: .init(lineWidth: 2.3, lineJoin: .round))
            var writing = Path()
            for y: CGFloat in [23, 30, 37] {
                writing.move(to: .init(x: 14, y: y))
                writing.addQuadCurve(to: .init(x: 29, y: y), control: .init(x: 22, y: y - 4))
                writing.move(to: .init(x: 43, y: y - 2))
                writing.addQuadCurve(to: .init(x: 56, y: y - 3), control: .init(x: 50, y: y - 6))
            }
            context.stroke(writing, with: .color(style.pencil.opacity(0.56)),
                           style: .init(lineWidth: 1.8, lineCap: .round))
            var ribbon = Path()
            ribbon.addLines([.init(x: 43, y: 43), .init(x: 53, y: 42), .init(x: 52, y: 59),
                             .init(x: 47, y: 55), .init(x: 41, y: 60)])
            context.fill(ribbon, with: .color(Color(red: 1, green: 0.41, blue: 0.31)))
        }
        .frame(width: 68, height: 64)
        .fixedSize()
    }
}

struct MapSectionHeading: View {
    let section: ChapterMap.Section
    let scene: ChapterMapScene
    let style: ChapterMapStyle
    let tone: ChapterMapStyle.Branch
    let level: ChapterMapPresentation
    let trailingLead: Bool

    var body: some View {
        if level.structureOnly {
            MapCompactHeading(title: section.title, count: level.counts(section, in: scene),
                              size: level.sectionFont, weight: .bold, style: style)
        } else {
            HStack(spacing: 0) {
                detail.layoutPriority(1)
                if trailingLead {
                    LinearGradient(colors: [tone.trunk.opacity(0.1), tone.trunk],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(height: 1.4)
                        .padding(.leading, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.82)
            HStack(spacing: 6) {
                Text(Chapter(title: "", pages: section.source.pages).pageLabel)
                    .layoutPriority(-1)
                if !section.expanded, let count = scene.descendants[section.id] { Text("含 \(count) 节") }
                if section.cardCount > 0 { Text("· \(section.cardCount) 张卡") }
                if section.source.needsReview { Text("待核对").foregroundStyle(tone.ink) }
                if let count = scene.supplements[section.id]?.count {
                    Text("AI 补充 \(count)").foregroundStyle(style.ink(for: .suggested))
                }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(style.secondary)
            .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    /// 仅对已有的数字小节号着色，不按分支次序生成编号。
    private var title: AttributedString {
        var text = AttributedString(section.title)
        let prefix = section.title.prefix { $0.isNumber || $0 == "." }
        if !style.guided, prefix.first?.isNumber == true,
           section.title.dropFirst(prefix.count).first?.isWhitespace == true,
           let span = text.range(of: String(prefix)) {
            text[span].foregroundColor = tone.ink
        }
        return text
    }
}

struct MapGroupHeading: View {
    let group: ChapterMap.Group
    let summary: ChapterMap.Summary?
    let style: ChapterMapStyle
    let level: ChapterMapPresentation

    private var plain: Bool { group.id.kind == .section && !group.hasPersonalTitle }
    private var count: String { "\(group.cardIDs.count) 张" }

    var body: some View {
        if level.structureOnly {
            MapCompactHeading(title: (group.isAITopic ? "AI · " : "") + group.canvasTitle,
                              count: count, size: level.sectionFont * (plain ? 0.62 : 0.76),
                              weight: plain ? .regular : .semibold, style: style)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if group.isAITopic {
                        Text(group.hasPersonalTitle ? "AI 主题 · 我的标题" : "AI 主题")
                            .foregroundStyle(style.ink(for: .suggested))
                            .font(.system(size: 14, weight: .medium))
                    } else {
                        Text(group.canvasTitle)
                            .font(.system(size: plain ? 16 : 18, weight: plain ? .medium : .semibold))
                            .foregroundStyle(plain ? style.secondary : style.title)
                    }
                    Spacer(minLength: 0)
                    Text(count).font(.system(size: 14)).foregroundStyle(style.secondary).fixedSize()
                }
                .lineLimit(1)
                if group.isAITopic {
                    Text(group.canvasTitle).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                }
                if !style.guided, let summary, let text = summary.text {
                    Text((summary.needsReview ? "待核对 · " : "") +
                         (summary.decision == nil ? "AI 摘要 · \(text)" : "我的修订 · \(text)"))
                        .font(.system(size: 15)).lineLimit(2)
                } else if group.retained {
                    Text("保留的主题").font(.system(size: 14)).foregroundStyle(style.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MapCompactHeading: View {
    let title: String
    let count: String
    let size: CGFloat
    let weight: Font.Weight
    let style: ChapterMapStyle

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: size, weight: weight))
            Spacer(minLength: 0)
            if !count.isEmpty {
                Text(count).font(.system(size: min(26, size * 0.82), weight: .medium))
                    .foregroundStyle(style.secondary)
                    .layoutPriority(1)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }
}

struct MapRelationCaption: View {
    let link: ChapterMapLayout.Relation
    let mark: ChapterMapStyle.Relation
    let style: ChapterMapStyle
    let level: ChapterMapPresentation

    // 水平贯通时让原路径从两行之间通过。折转或竖直进出时用不透明纸底护字。
    private var horizontal: Bool {
        let box = link.label
        return !level.structureOnly && link.points.contains(.init(x: box.minX, y: box.midY))
            && link.points.contains(.init(x: box.maxX, y: box.midY))
    }

    var body: some View {
        let through = horizontal
        Group {
            if level.structureOnly {
                Text("\(mark.owner) \(link.name)")
                    .font(.system(size: 22, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.68)
            } else {
                VStack(spacing: 4) {
                    Text(link.name).font(.system(size: 17, weight: .bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(through ? style.canvas : Color.clear)
                    Text(mark.owner).font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(through ? style.canvas : Color.clear)
                }
                .lineLimit(1)
            }
        }
        .foregroundStyle(mark.ink)
        .frame(width: link.label.width, height: link.label.height)
        .background {
            if !through {
                RoundedRectangle(cornerRadius: 10)
                    .fill(style.canvas)
                    .strokeBorder(mark.ink.opacity(0.32), lineWidth: 1)
            }
        }
    }
}
