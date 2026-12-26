import SwiftUI

extension ChapterMap.Group {
    var heading: String {
        switch id.kind {
        case .section: hasPersonalTitle ? "我的分组 · \(title)" : "本节卡片"
        case .theme: "我的主题 · \(title)"
        case .ai: (hasPersonalTitle ? "AI 主题 · 我的标题 · " : "AI 主题 · ") + title
        }
    }
}

/// 用原书位置区分同名卡。个人标题和 AI 补充不能充当原文。
struct ChapterMapEndpoint: View {
    let review: ChapterMapReview
    let card: ChapterMap.Card
    var complete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(review.position(card)).font(.subheadline).foregroundStyle(.secondary)
            if let title = card.original.customTitle { Text("我的标题 · \(title)").font(.headline) }
            if let anchor = card.source.text {
                Text("原书 · \(anchor.quote)").lineLimit(complete ? nil : 3)
            } else if let copy = card.original.attachments.first {
                Label("我的手写", systemImage: "pencil.line").font(.subheadline)
                InkPreview(copy: copy, height: complete ? 140 : 68)
            }
            if let note = card.original.note { Text("我的备注 · \(note)").font(.callout).lineLimit(complete ? nil : 2) }
            if let item = card.original.acceptedSupplement {
                Text("AI 补充 · 已采纳 · \(item.title)").font(.callout).foregroundStyle(.purple)
            }
            if card.groupingNeedsReview { Text("归属待核对").foregroundStyle(.orange) }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .multilineTextAlignment(.leading)
    }
}

struct ChapterMapProposal: View {
    let controls: ChapterMapControls
    let source: ChapterOutline.Source
    let item: OrganizationItem
    let summary: ChapterMap.Summary?
    let current: Bool
    var detail = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(summary == nil ? "AI 补充 · 待采纳" : "AI 提炼", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.purple)
            Text(item.title).font(.headline)
            if let summary, case .revised(let text) = summary.decision {
                Label("我的修订", systemImage: "pencil").font(.subheadline.bold())
                Text(text)
                if detail {
                    Text("AI 原建议").font(.subheadline.bold()).foregroundStyle(.purple)
                    Text(item.summary)
                }
            } else { Text(item.summary) }
            if summary?.needsReview ?? (item.needsReview || !current) {
                Text("依据待核对").foregroundStyle(.orange)
            }
            ForEach(Array(item.anchors.enumerated()), id: \.offset) { _, anchor in
                Button { controls.actions.locate(.passage(source, anchor)) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("原书依据 · 第 \(anchor.page.index + 1) 页", systemImage: "text.quote")
                        Text(anchor.quote).foregroundStyle(.primary)
                    }.multilineTextAlignment(.leading).frame(minHeight: 44)
                }
                .font(.callout)
                .accessibilityIdentifier("organization.evidence")
            }
            if let summary {
                if !detail {
                    Button("核对原建议与引用", systemImage: "text.magnifyingglass") {
                        controls.show(.summary(summary.id))
                    }.frame(minHeight: 44).accessibilityIdentifier("map.review")
                }
            } else if controls.actions.editable && !item.needsReview {
                if current {
                    Button("采纳到本章卡片") { controls.actions.save(.supplement(item)) }
                        .buttonStyle(.bordered).accessibilityIdentifier("organization.adopt")
                } else {
                    Text("依据有变化，请重新整理后再采纳。").font(.footnote).foregroundStyle(.orange)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
