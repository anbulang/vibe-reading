import SwiftUI

struct OrganizationActions {
    let editable: Bool
    let locate: (OrganizationReview.Location) -> Void
    let save: (OrganizationReview.Change) -> Void
}

struct OrganizationSection: View {
    let session: ReaderSession
    let snapshot: OrganizationSnapshot
    let section: ChapterMaterials.Section
    let items: [OrganizationItem]
    let actions: OrganizationActions
    @State private var temporaryExpansion: Bool?
    @State private var editing = false
    @State private var title = ""

    private var source: ChapterOutline.Source { section.source }
    private var saved: ChapterMaterials? { snapshot.review.edition?.materials }
    private var adjustment: OrganizationArchive.Adjustment? {
        saved.flatMap { snapshot.review.archive.adjustment(for: section, in: $0) }
    }
    private var canAdjust: Bool {
        actions.editable && saved?.sections.contains(where: { $0.source == source }) == true
    }
    private var expanded: Bool { temporaryExpansion ?? adjustment?.expanded ?? section.expanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                if canAdjust { actions.save(.expanded(section, !expanded)) }
                else { temporaryExpansion = !expanded }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary).frame(width: 16)
                    Text(adjustment?.title ?? source.title).font(.headline).multilineTextAlignment(.leading)
                    Spacer()
                    if !section.cards.isEmpty {
                        Label("\(section.cards.count)", systemImage: "rectangle.stack")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "已展开" : "已折叠")
            .accessibilityIdentifier("organization.section.\(section.id)")
            if adjustment?.title != nil { Text("原书 · \(source.title)").foregroundStyle(.secondary) }
            HStack {
                Button {
                    actions.locate(.section(source))
                } label: {
                    let pages = Chapter(title: source.title, pages: source.pages).pageLabel
                    Label("原书 · \(pages)", systemImage: "book")
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("organization.original")
                if source.needsReview { Text("待核对").foregroundStyle(.orange) }
                Spacer()
                if canAdjust {
                    Button {
                        title = adjustment?.title ?? source.title
                        editing = true
                    } label: {
                        Image(systemName: "pencil").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("修改小节标题").accessibilityIdentifier("organization.rename")
                }
            }.font(.subheadline)
            if expanded {
                if section.cards.isEmpty && items.isEmpty {
                    Text("这一节还没有收录材料。").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(section.cards) { entry in
                    if let card = snapshot.cards[entry.id] {
                        Divider()
                        OrganizationCard(session: session, card: card, entry: entry, actions: actions)
                    }
                }
            } else if !items.isEmpty {
                Text("含 \(items.count) 条 AI 整理或补充").font(.footnote).foregroundStyle(.secondary)
            }
            if expanded {
                ForEach(items) { item in
                    Divider()
                    proposal(item)
                }
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .alert("小节标题", isPresented: $editing) {
            TextField("留空恢复原名", text: $title)
            Button("取消", role: .cancel) {}
            Button("保存") { actions.save(.title(section, title)) }
        } message: { Text("只改本机材料中的标题，留空恢复原名。") }
    }

    private func proposal(_ item: OrganizationItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(item.kind == .summary ? "AI 整理" : "AI 补充 · 待采纳", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.purple)
            Text(item.title).font(.headline)
            Text(item.summary)
            if item.needsReview { Text("依据待核对").foregroundStyle(.orange) }
            ForEach(Array(item.anchors.enumerated()), id: \.offset) { _, anchor in
                Button { actions.locate(.passage(source, anchor)) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("原书依据 · 第 \(anchor.page.index + 1) 页", systemImage: "text.quote")
                        Text(anchor.quote).foregroundStyle(.primary)
                    }.multilineTextAlignment(.leading)
                }
                .font(.callout)
                .accessibilityIdentifier("organization.evidence")
            }
            ForEach(item.cardIDs, id: \.self) { id in
                if let entry = section.cards.first(where: { $0.id == id }), let card = snapshot.cards[id] {
                    Button { actions.locate(.card(card)) } label: {
                        Label("原卡 · 第 \(card.source.page.index + 1) 页 · \(card.source.title)", systemImage: "rectangle.stack")
                            .lineLimit(3).multilineTextAlignment(.leading)
                    }.font(.callout)
                    ForEach(entry.messages.filter { item.messageIDs.contains($0.id) }) { message in
                        if let original = card.conversation.messages.first(where: { $0.id == message.id }) {
                            Text("引用\(message.label) · \(original.text)").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                } else { Text("原卡已删除或来源有变").font(.callout).foregroundStyle(.orange) }
            }
            if item.kind == .supplement, actions.editable, !item.needsReview {
                if snapshot.suggestionsCurrent {
                    Button("采纳到本章卡片") { actions.save(.supplement(item)) }
                        .buttonStyle(.bordered).accessibilityIdentifier("organization.adopt")
                } else {
                    Text("依据有变化，请重新整理后再采纳。").font(.footnote).foregroundStyle(.orange)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension ChapterMaterials.Message {
    var label: String {
        switch kind {
        case .question: "我的提问"
        case .answer: "AI 解答"
        case .example: "离线示例"
        }
    }
}

private struct OrganizationCard: View {
    let session: ReaderSession
    let card: ReadingCard
    let entry: ChapterMaterials.Card
    let actions: OrganizationActions

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { actions.locate(.card(card)) } label: {
                Label("查看原卡 · 第 \(card.source.page.index + 1) 页", systemImage: "rectangle.stack")
                    .frame(minHeight: 44)
            }.accessibilityIdentifier("organization.card")
            if entry.needsReview { Text("原卡归属待核对").foregroundStyle(.orange).font(.footnote) }
            if let anchor = card.source.text {
                Text("原书摘录").font(.caption.bold()).foregroundStyle(.secondary)
                Text(anchor.quote).padding(.leading, 12)
                    .overlay(alignment: .leading) { Capsule().fill(.secondary).frame(width: 3) }
            }
            if let item = card.acceptedSupplement { AcceptedSupplement(card: card, item: item) }
            if let title = card.customTitle { Text("我的标题 · \(title)").font(.headline) }
            if let note = card.note { Text("我的备注 · \(note)") }
            ForEach(card.attachments.filter { entry.attachmentIDs.contains($0.id) }) { copy in
                Button { actions.locate(.attachment(card, copy)) } label: {
                    VStack(alignment: .leading) {
                        Label("我的手写 · 第 \(copy.page.index + 1) 页", systemImage: "pencil.line")
                        InkPreview(copy: copy, height: 100)
                    }
                }
                if let text = session.organization.recognizedText(for: copy) {
                    Text("手写识别 · \(text)").font(.callout)
                } else if copy.inkOnly == true {
                    Text("仅保留原迹").font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(entry.messages) { message in
                if let original = card.conversation.messages.first(where: { $0.id == message.id }) {
                    messageRow(message, text: original.text)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func messageRow(_ message: ChapterMaterials.Message, text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let index = (entry.messages.firstIndex(where: { $0.id == message.id }) ?? 0) + 1
            Text("\(index) · \(message.label)").font(.caption.bold())
                .foregroundStyle(message.kind == .question ? Color.accentColor : .secondary)
            if let id = message.correctionOf, let prior = entry.messages.firstIndex(where: { $0.id == id }) {
                Text("更正第 \(prior + 1) 条回答").font(.footnote)
            }
            Text(text)
            if entry.unansweredIDs.contains(message.id) { Text("尚无有效答复").font(.footnote).foregroundStyle(.secondary) }
            if message.needsReview { Text("来源待核对").foregroundStyle(.orange).font(.footnote) }
        }.padding(.vertical, 4)
    }
}
