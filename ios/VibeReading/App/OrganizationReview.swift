import SwiftUI

struct OrganizationActions {
    let editable: Bool
    let locate: (OrganizationReview.Location) -> Void
    let save: (OrganizationReview.Change) -> Void
}

struct ChapterMapControls {
    let actions: OrganizationActions
    let show: (ChapterMapSelection) -> Void
    let edit: (ChapterMapDraft.Target) -> Void
    let commit: (ChapterMapChange) -> Void
    let toggle: (ChapterMap.Node, Bool) -> Void
}

struct OrganizationSection: View {
    let session: ReaderSession
    let review: ChapterMapReview
    let branch: ChapterMapReview.Branch
    let controls: ChapterMapControls

    private var section: ChapterMap.Section { branch.section }
    private var source: ChapterOutline.Source { section.source }
    private var actions: OrganizationActions { controls.actions }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                controls.toggle(.section(section.key), !section.expanded)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: section.expanded ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary).frame(width: 16)
                    Text(section.title).font(.headline).multilineTextAlignment(.leading)
                    Spacer()
                    if section.cardCount > 0 {
                        Label("\(section.cardCount)", systemImage: "rectangle.stack")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(section.expanded ? "已展开" : "已折叠")
            .accessibilityIdentifier("organization.section.\(section.id)")
            if section.title != source.title { Text("原书 · \(source.title)").foregroundStyle(.secondary) }
            HStack {
                Button {
                    actions.locate(.section(source))
                } label: {
                    let pages = Chapter(title: source.title, pages: source.pages).pageLabel
                    Label("原书 · \(pages)", systemImage: "book").frame(minHeight: 44)
                }.accessibilityIdentifier("organization.original")
                if source.needsReview { Text("待核对").foregroundStyle(.orange) }
                Spacer()
                if actions.editable && review.map.canAdjustSection(section.key) {
                    Button { controls.edit(.title(.section(section.key))) } label: {
                        Image(systemName: "pencil").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("修改小节标题").accessibilityIdentifier("organization.rename")
                }
            }.font(.subheadline)
            let total = branch.summaries.count + branch.suggestions.count
            if section.expanded {
                if branch.groups.isEmpty && total == 0 {
                    Text("这一节还没有收录材料。").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(branch.groups) { group in
                    Divider()
                    Button { controls.show(.node(.group(group.id))) } label: {
                        Label(group.heading, systemImage: "rectangle.stack")
                            .font(.headline).frame(minHeight: 44)
                    }.accessibilityIdentifier("map.outlineGroup")
                    ForEach(group.cardIDs, id: \.self) { id in
                        if let card = review.map[id] {
                            OrganizationCard(session: session, card: card, position: review.position(card), actions: actions)
                            Button("卡片详情与关系", systemImage: "link") { controls.show(.node(.card(id))) }
                                .frame(minHeight: 44)
                            Divider()
                        }
                    }
                }
                ForEach(branch.summaries) { summary in
                    ChapterMapProposal(controls: controls, source: source, item: summary.original,
                                       summary: summary, current: review.map.current)
                    Divider()
                }
                ForEach(branch.suggestions) { item in
                    ChapterMapProposal(controls: controls, source: source, item: item,
                                       summary: nil, current: review.map.current)
                    Divider()
                }
            } else if total > 0 {
                Text("含 \(total) 条提炼或补充").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }
}

struct OrganizationCard: View {
    let session: ReaderSession
    let card: ChapterMap.Card
    let position: String
    let actions: OrganizationActions
    var detail = false

    var body: some View {
        let original = card.original
        LazyVStack(alignment: .leading, spacing: 10) {
            Button { actions.locate(.card(original)) } label: {
                Label((detail ? "回原文" : "查看原卡") + " · " + position, systemImage: "book")
                    .frame(minHeight: 44).multilineTextAlignment(.leading)
            }.accessibilityIdentifier(detail ? "map.source" : "organization.card")
            if card.groupingNeedsReview { Text("原卡归属待核对").foregroundStyle(.orange).font(.footnote) }
            if let anchor = original.source.text {
                Text("原书摘录").font(.caption.bold()).foregroundStyle(.secondary)
                Text(anchor.quote).padding(.leading, 12)
                    .overlay(alignment: .leading) { Capsule().fill(.secondary).frame(width: 3) }
            }
            if let item = original.acceptedSupplement { AcceptedSupplement(card: original, item: item) }
            if let title = original.customTitle { Text("我的标题 · \(title)").font(.headline) }
            if let note = original.note { Text("我的备注 · \(note)") }
            ForEach(original.attachments) { copy in
                Button { actions.locate(.attachment(original, copy)) } label: {
                    VStack(alignment: .leading) {
                        Label("我的手写 · 第 \(copy.page.index + 1) 页", systemImage: "pencil.line")
                        InkPreview(copy: copy, height: detail ? 180 : 100)
                    }
                }.accessibilityIdentifier("map.attachment")
                if let text = session.organization.recognizedText(for: copy) {
                    Text("手写识别 · \(text)").font(.callout)
                } else if copy.inkOnly == true {
                    Text("仅保留原迹").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !card.entry.messages.isEmpty {
                Divider()
                Text("原卡问答 · \(card.entry.messages.count) 条").font(.headline)
                ForEach(card.dialogue()) { ChapterMapMessage(line: $0) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChapterMapMessage: View {
    let line: ChapterMap.Card.Line

    private var label: String {
        switch line.message.kind {
        case .question: "我的提问"
        case .answer: "AI 解答"
        case .example: "离线示例"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(line.number) · \(label)").font(.caption.bold())
                .foregroundStyle(line.message.kind == .question ? Color.accentColor : .secondary)
            if let prior = line.corrects { Text("更正第 \(prior) 条回答").font(.footnote) }
            Text(line.text)
            if line.unanswered { Text("尚无有效答复").font(.footnote).foregroundStyle(.secondary) }
            if line.message.needsReview { Text("来源待核对").foregroundStyle(.orange).font(.footnote) }
        }.padding(.vertical, 4)
    }
}
