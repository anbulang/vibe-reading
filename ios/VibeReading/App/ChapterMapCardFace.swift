import SwiftUI

private extension ChapterMapCardSource {
    var icon: String {
        switch self {
        case .excerpt, .excerptTitle: "book"
        case .handwriting, .handwritingTitle: "pencil"
        case .question: "ellipsis.bubble"
        case .accepted: "sparkles"
        }
    }
}

private struct MapCardPaper: View {
    let style: ChapterMapStyle
    var selected = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        shape.fill(style.paper)
            .shadow(color: .black.opacity(style.scheme == .dark ? 0.20 : 0.09), radius: 4, y: 3)
            .overlay(shape.strokeBorder(selected ? style.pencil : style.secondary.opacity(0.18),
                                        lineWidth: selected ? 3 : 1))
    }
}

/// 远景只画来源和选择状态，文字与附件数留给放大或朗读。
private struct MapSourceSymbol: View {
    let source: ChapterMapCardSource
    let style: ChapterMapStyle
    var selected = false

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: source.icon)
                .font(.system(size: 82, weight: .medium))
                .foregroundStyle(style.guided ? style.pencil : style.secondary)
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(style.pencil)
            }
        }
    }
}

/// 线索卡不接收完整卡片、会话或图谱。选择标志与朗读沿用同一来源。
struct MapClueFace: View {
    let clue: OutputGuide.Clue
    let style: ChapterMapStyle
    let level: ChapterMapPresentation
    let selected: Bool

    var body: some View {
        Group {
            if level.showCardTitles {
                caption
            } else {
                MapSourceSymbol(source: clue.source, style: style, selected: selected)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipped()
        .background(MapCardPaper(style: style, selected: selected))
        .accessibilityElement(children: .ignore)
    }

    private var caption: some View {
        let compact = level.structureOnly
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: clue.source.icon)
                    .font(.system(size: compact ? 25 : 20, weight: .medium))
                    .foregroundStyle(style.pencil)
                Text(clue.heading)
                    .font(.system(size: compact ? 21 : 17, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(style.pencil)
                        .font(.system(size: compact ? 28 : 22, weight: .semibold))
                }
            }
            Text(clue.text)
                .font(.system(size: compact ? min(36, level.sectionFont) : 24, weight: .bold))
                .foregroundStyle(style.title)
                .lineLimit(2).minimumScaleFactor(0.8)
                .frame(maxHeight: .infinity, alignment: .leading)
            Rectangle().fill(style.secondary.opacity(0.22)).frame(height: 1)
            Text("第 \(clue.page) 页")
                .font(.system(size: compact ? 21 : 16, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.76)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 17).padding(.vertical, 12)
        .foregroundStyle(style.secondary)
    }
}

struct MapCardFace: View {
    let content: ChapterMapCardContent
    let style: ChapterMapStyle
    let level: ChapterMapPresentation
    let headerLabel: String

    var body: some View {
        Group {
            if !level.showCardTitles {
                MapSourceSymbol(source: content.source, style: style)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(headerLabel)
            } else if level.structureOnly {
                overview
            } else {
                detail
            }
        }
        .foregroundStyle(style.title)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipped()
        .background(MapCardPaper(style: style))
    }

    private var overview: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: content.source.icon)
                Text(content.source.rawValue).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.system(size: min(30, level.sectionFont * 0.8), weight: .medium))
            .foregroundStyle(style.secondary)
            if let heading = content.overviewHeading {
                Text(heading)
                    .font(.system(size: level.sectionFont * 0.88, weight: .bold))
                    .lineLimit(1)
            }
            metadata
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headerLabel)
    }

    private var detail: some View {
        let dense = content.note != nil || content.ink != nil
        return VStack(alignment: .leading, spacing: dense ? 4 : 6) {
            VStack(alignment: .leading, spacing: dense ? 4 : 6) {
                if let title = content.title {
                    Text(title).font(.system(size: 25, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.82)
                }
                if let text = content.text {
                    let lead = content.title == nil
                    Text(text)
                        .font(.system(size: lead ? 21 : 18, weight: lead ? .semibold : .regular))
                        .lineLimit((lead ? 3 : 2) - (content.note == nil ? 0 : 1))
                        .textRenderer(MarkedExcerpt(highlight: content.highlight))
                } else if let copy = content.ink {
                    let height: CGFloat = content.title == nil ? 76 : 46
                    InkPreview(copy: copy, height: content.note == nil ? height : height - 20)
                }
                if let note = content.note {
                    Text("备注 · \(note)").font(.system(size: 15))
                        .foregroundStyle(style.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: content.title == nil ? .leading : .topLeading)
            metadata
            Rectangle().fill(style.secondary.opacity(0.22)).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: content.source.icon).accessibilityHidden(true)
                Text(content.ink == nil ? content.source.rawValue : "我的手写 · 查看原迹")
                Spacer(minLength: 2)
                Text("第 \(content.page) 页").accessibilityLabel(headerLabel)
                Image(systemName: "arrow.up.right").accessibilityHidden(true)
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(style.secondary)
            .lineLimit(1).minimumScaleFactor(0.76)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 11)
    }

    @ViewBuilder private var metadata: some View {
        if content.needsReview || content.attachmentCount > 0 || content.messageCount > 0 {
            HStack(spacing: 10) {
                if content.needsReview { Text("待核对") }
                if content.attachmentCount > 0 {
                    Text("手写 \(content.attachmentCount) 份")
                }
                if content.messageCount > 0 {
                    Text("对话 \(content.messageCount) 条")
                }
                if content.unanswered { Text("未答") }
            }
            .font(.system(size: level.structureOnly ? 17 : 14, weight: .medium))
            .foregroundStyle(style.secondary)
            .lineLimit(1).minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 仅按每行实际宽度标记摘录，保留末行留白。
private struct MarkedExcerpt: TextRenderer {
    let highlight: HighlightColor?

    private var tint: Color {
        switch highlight {
        case .yellow: .yellow
        case .green: .green
        case .pink: .pink
        case .blue: .blue
        case .aurora: .purple
        case nil: .clear
        }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            if highlight != nil {
                let rect = line.typographicBounds.rect.insetBy(dx: -3, dy: 1)
                context.fill(Path(roundedRect: rect, cornerRadius: rect.height * 0.4),
                             with: .color(tint.opacity(0.26)))
            }
            context.draw(line)
        }
    }
}
