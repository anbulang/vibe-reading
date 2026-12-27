import SwiftUI

/// 导航只记录稳定标识，详情始终从当前章重新取值。
struct ChapterMapInspector: View {
    let review: ChapterMapReview
    let selection: ChapterMapSelection
    let session: ReaderSession
    let controls: ChapterMapControls
    let backLabel: String
    let back: () -> Void

    private var map: ChapterMap { review.map }
    private var editable: Bool { map.canEdit && controls.actions.editable }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(backLabel, systemImage: "chevron.left", action: back)
                    .frame(minHeight: 44).accessibilityIdentifier("map.back")
                Spacer()
            }.padding(.horizontal)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    content
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding().frame(maxWidth: .infinity)
            }
        }
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder private var content: some View {
        switch selection {
        case .index: index
        case .node(let node): details(node)
        case .relation(let id):
            if let link = map.relations.first(where: { $0.id == id }) {
                relation(link)
            } else { unavailable }
        case .summary(let id):
            if let entry = review.summaries.first(where: { $0.id == id }) {
                summary(entry)
            } else { unavailable }
        case .supplement(let id):
            if let item = map.suggestions.first(where: { $0.id == id }),
               let source = map.sections.first(where: { $0.id == item.sectionID })?.source {
                ChapterMapProposal(controls: controls, source: source, item: item,
                                   summary: nil, current: map.current, detail: true)
            } else if let card = map.cards.first(where: { $0.original.acceptedSupplement?.id == id }) {
                Text("AI 补充 · 已采纳").font(.headline)
                endpoint(card.id)
            } else { unavailable }
        }
    }

    private var unavailable: some View {
        Label("材料已变动，请返回后重新选择。", systemImage: "exclamationmark.circle")
            .foregroundStyle(.orange)
    }

    @ViewBuilder private var index: some View {
        Text("关系").font(.title2.bold())
        if map.relations.isEmpty {
            Text("本章还没有关系。").foregroundStyle(.secondary)
        }
        if editable && map.cards.count > 1 {
            Text("打开任意原卡，点「添加关系」即可在本机连线。").font(.callout)
        }
        ForEach(map.relations) { linkButton($0) }
        Divider()
        Text("提炼与补充").font(.title2.bold())
        if review.summaries.isEmpty && map.suggestions.isEmpty {
            Text("本章还没有提炼或补充。").foregroundStyle(.secondary)
        }
        ForEach(review.summaries) { summaryButton($0) }
        ForEach(map.suggestions) { supplementButton($0) }
        Divider()
        Text("浏览分支").font(.title2.bold())
        if editable && !map.offsets.isEmpty {
            Button("全部恢复自动位置", systemImage: "arrow.uturn.backward") { controls.commit(.resetPositions) }
                .frame(minHeight: 44).accessibilityIdentifier("map.resetAll")
        }
        ForEach(review.outline) { branch in
            Button(branch.section.title) { controls.show(.node(.section(branch.section.key))) }
                .font(.headline).frame(minHeight: 44)
            ForEach(branch.groups) { group in
                groupButton(group)
                ForEach(group.cardIDs, id: \.self) { endpoint($0) }
            }
            Divider()
        }
    }

    @ViewBuilder private func details(_ node: ChapterMap.Node) -> some View {
        switch node {
        case .section(let key):
            if let branch = review.outline.first(where: { $0.section.key == key }) {
                let section = branch.section
                Text(section.title).font(.title2.bold())
                if section.title != key.source.title { Text("原书 · \(key.source.title)") }
                if key.source.needsReview { Text("小节范围待核对").foregroundStyle(.orange) }
                Button("回原文 · \(Chapter(title: "", pages: key.source.pages).pageLabel)") {
                    controls.actions.locate(.section(key.source))
                }.frame(minHeight: 44).accessibilityIdentifier("map.source")
                tools(node, expanded: section.expanded, rename: map.canAdjustSection(key))
                ForEach(branch.groups) { groupButton($0) }
                ForEach(branch.summaries) { summaryButton($0) }
                ForEach(branch.suggestions) { supplementButton($0) }
            } else { unavailable }
        case .group(let id):
            if let group = map.groups.first(where: { $0.id == id }) {
                Text(group.heading).font(.title2.bold())
                Text("所在小节 · \(id.section.source.title)").foregroundStyle(.secondary)
                if group.retained { Text("保留的 AI 主题，当前分组由你管理。").font(.callout) }
                tools(node, expanded: group.expanded)
                if editable && group.canRemove {
                    Button("移除空主题", role: .destructive) { controls.commit(.removeTheme(id)) }
                        .frame(minHeight: 44).accessibilityIdentifier("map.removeTheme")
                }
                if let summary = review.summaries.first(where: { $0.id == id }) { summaryButton(summary) }
                Text("\(group.cardIDs.count) 张原卡").font(.headline)
                ForEach(group.cardIDs, id: \.self) { endpoint($0) }
            } else { unavailable }
        case .card(let id):
            if let card = map[id] {
                if let group = map.groups.first(where: { $0.id == card.groupID }) {
                    Button("当前归组 · \(group.id.section.source.title) · \(group.heading)") {
                        controls.show(.node(.group(group.id)))
                    }.font(.subheadline).frame(minHeight: 44)
                }
                tools(node, expanded: nil)
                ForEach(review.relations(for: id)) { linkButton($0) }
                ForEach(review.summaries.filter { $0.original.cardIDs.contains(id) }) { summaryButton($0) }
                OrganizationCard(session: session, card: card, position: review.position(card),
                                 actions: controls.actions, detail: true)
            } else { unavailable }
        }
    }

    private func tools(_ node: ChapterMap.Node, expanded: Bool?, rename: Bool = true) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132))], alignment: .leading) {
            if editable {
                if rename {
                    Button("改标题", systemImage: "pencil") { controls.edit(.title(node)) }
                        .accessibilityIdentifier("map.rename")
                }
                if case .card(let id) = node {
                    Button("调整归组", systemImage: "rectangle.stack") { controls.edit(.grouping(id)) }
                        .accessibilityIdentifier("map.grouping")
                    if map.cards.count > 1 {
                        Button("添加关系", systemImage: "link.badge.plus") { controls.edit(.connect(id)) }
                            .accessibilityIdentifier("map.connect")
                    }
                }
                if map.offsets[node] != nil {
                    Button("恢复自动位置", systemImage: "arrow.uturn.backward") { controls.commit(.resetPosition(node)) }
                        .accessibilityIdentifier("map.reset")
                }
            }
            if let expanded {
                Button(expanded ? "在脑图中折叠" : "在脑图中展开", systemImage: expanded ? "minus.circle" : "plus.circle") {
                    controls.toggle(node, !expanded)
                }
            }
        }.controlSize(.large).buttonStyle(.bordered)
    }

    private func linkButton(_ link: ChapterMap.Relation) -> some View {
        Button { controls.show(.relation(link.id)) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Label("\(link.origin.mapLabel) · \(link.kind.name) · \(link.kind.reading)", systemImage: "link")
                    .font(.headline)
                ForEach([link.from, link.to], id: \.self) { id in
                    if let card = map[id] {
                        let side = id == link.from ? "甲" : "乙"
                        Text("\(side) · \(review.position(card)) · \(card.original.customTitle ?? card.source.title)")
                            .lineLimit(2).foregroundStyle(.primary)
                    }
                }
                if link.needsReview { Text("依据待核对").foregroundStyle(.orange) }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }.accessibilityIdentifier("map.link")
    }

    @ViewBuilder private func relation(_ link: ChapterMap.Relation) -> some View {
        Text("\(link.origin.mapLabel) · \(link.kind.name)").font(.title2.bold())
        Label(link.kind.reading, systemImage: link.kind == .contrast ? "arrow.left.arrow.right" : "arrow.right")
            .font(.headline)
        if let suggestion = link.suggestion {
            Text("AI 推断 · \(suggestion.reason)").foregroundStyle(.purple)
        }
        if link.needsReview { Text("依据待核对").foregroundStyle(.orange) }
        if editable {
            if link.origin == .suggested && !link.needsReview {
                Button("采纳 AI 关系") { controls.commit(.accept(link.id)) }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("map.accept")
            }
            Button("移除关系，保留原卡", role: .destructive) { controls.commit(.remove(link.id)) }
                .frame(minHeight: 44).accessibilityIdentifier("map.remove")
        }
        ForEach([link.from, link.to], id: \.self) { id in
            if let card = map[id] {
                Divider()
                Text(id == link.from ? "甲 · 原卡" : "乙 · 原卡").font(.headline)
                ChapterMapEndpoint(review: review, card: card, complete: true)
                HStack {
                    Button("查看完整卡片") { controls.show(.node(.card(id))) }
                    Spacer()
                    Button("回原文", systemImage: "book") { controls.actions.locate(.card(card.original)) }
                        .accessibilityIdentifier("map.source")
                }.frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private func summary(_ entry: ChapterMap.Summary) -> some View {
        let item = entry.original
        ChapterMapProposal(controls: controls, source: entry.id.section.source, item: item,
                           summary: entry, current: map.current, detail: true)
        if editable && entry.canDecide {
            HStack {
                Button("修订提炼", systemImage: "pencil") { controls.edit(.revision(entry.id)) }
                    .accessibilityIdentifier("map.revise")
                Spacer()
                Button("拒绝提炼", role: .destructive) { controls.commit(.decide(entry.id, .rejected)) }
                    .accessibilityIdentifier("map.reject")
            }.buttonStyle(.bordered).controlSize(.large)
        }
        Divider()
        Text("相关原卡与引用").font(.headline)
        let cards = item.cardIDs.compactMap { map[$0] }
        let lines = Dictionary(cards.map { ($0.id, $0.dialogue(citing: item)) }, uniquingKeysWith: { a, _ in a })
        if cards.count != item.cardIDs.count || lines.values.flatMap({ $0 }).count != item.messageIDs.count {
            unavailable
        }
        ForEach(cards) { card in
            Text("当前原卡").font(.caption.bold()).foregroundStyle(.secondary)
            endpoint(card.id)
            let evidence = card.personalEvidence(for: item)
            let expected = item.personalSources?.filter {
                switch $0 {
                case .ink(let id, _), .note(let id): id == card.id
                }
            }.count ?? 0
            if expected != evidence.copies.count + (evidence.note == nil ? 0 : 1) {
                Text("引用的备注或手写已经变化，请核对当前原卡。").foregroundStyle(.orange)
            }
            if let note = evidence.note { Text("引用我的备注 · \(note)") }
            ForEach(evidence.copies) { copy in
                Button { controls.actions.locate(.attachment(card.original, copy)) } label: {
                    VStack(alignment: .leading) {
                        Label("引用我的手写 · 第 \(copy.page.index + 1) 页", systemImage: "pencil.line")
                        InkPreview(copy: copy, height: 120)
                    }
                }
                if let text = copy.recognizedText { Text("手写识别 · \(text)") }
            }
            ForEach(lines[card.id] ?? []) { ChapterMapMessage(line: $0) }
            Divider()
        }
    }

    private func groupButton(_ group: ChapterMap.Group) -> some View {
        Button("\(group.heading) · \(group.cardIDs.count) 张卡") { controls.show(.node(.group(group.id))) }
            .frame(minHeight: 44)
    }

    private func summaryButton(_ item: ChapterMap.Summary) -> some View {
        Button { controls.show(.summary(item.id)) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text((item.decision == nil ? "AI 提炼" : "我的修订") + " · " + item.original.title).font(.headline)
                Text(item.text ?? "").lineLimit(3).foregroundStyle(.primary)
                if item.needsReview { Text("待核对").foregroundStyle(.orange) }
            }.frame(minHeight: 44)
        }.accessibilityIdentifier("map.summary")
    }

    private func supplementButton(_ item: OrganizationItem) -> some View {
        Button("AI 补充 · \(item.title)") { controls.show(.supplement(item.id)) }.frame(minHeight: 44)
    }

    @ViewBuilder private func endpoint(_ id: UUID) -> some View {
        if let card = map[id] {
            Button { controls.show(.node(.card(id))) } label: {
                ChapterMapEndpoint(review: review, card: card)
            }.accessibilityIdentifier("map.endpoint")
        } else { unavailable }
    }
}
