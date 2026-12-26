import SwiftUI

struct ChapterMapWorkspace<Outline: View>: View {
    let snapshot: OrganizationSnapshot
    let generation: UUID
    let session: ReaderSession
    let actions: OrganizationActions
    @Binding var showingOutline: Bool
    @Binding var activity: Bool
    let save: (ChapterMapChange) async throws -> Void
    let reload: () -> Void
    @ViewBuilder let outline: () -> Outline

    private struct Request: Hashable {
        let generation: UUID
        let supplements: Bool
        let temporary: [ChapterMap.Node: Bool]
    }

    @State private var temporary: [ChapterMap.Node: Bool] = [:]
    @State private var prepared: (request: Request, scene: ChapterMapScene)?
    @State private var input = ChapterMapInteraction()
    @State private var selection: ChapterMapSelection?
    @State private var failed = false

    private var request: Request {
        .init(generation: generation, supplements: session.cloudSettings.supplementsEnabled,
              temporary: temporary)
    }

    var body: some View {
        VStack(spacing: 0) {
            modes
            Divider()
            if showingOutline {
                outline()
            } else if let prepared, prepared.request == request {
                let scene = prepared.scene
                if let selection {
                    ChapterMapInspector(scene: scene, selection: selection, actions: actions,
                                        select: { self.selection = $0 }, perform: { perform($0, in: scene) })
                        .id(selection)
                } else {
                    ChapterMapCanvas(scene: scene, input: $input) { perform($0, in: scene) }
                        .id(request)
                }
            } else {
                ProgressView("正在排布章节…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: request) {
            let key = request
            guard key != prepared?.request else { return }
            let supplements = key.supplements
            let expansion = key.temporary
            let scene = await Task.detached(priority: .userInitiated) { [snapshot] in
                ChapterMapScene(map: snapshot.chapterMap(supplements: supplements), temporary: expansion)
            }.value
            guard !Task.isCancelled else { return }
            prepared = (key, scene)
        }
        .alert("没有保存这次调整", isPresented: $failed) {
            Button("重新读取", action: reload)
            Button("留在这里", role: .cancel) {}
        } message: { Text("材料可能已更新，或本机写入失败。可重新读取后再试。") }
    }

    private var modes: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                heading
                Spacer()
                tabs
            }
            VStack(alignment: .leading, spacing: 2) {
                if !showingOutline { heading }
                tabs
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(snapshot.review.edition?.materials.chapter ?? "章节结构").font(.headline).lineLimit(1)
            Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }.frame(minWidth: 155, alignment: .leading)
    }

    private var status: String {
        let review = snapshot.review
        let edition = review.previous ? "上一版" : (review.canEdit ? "最新版" : "旧目录")
        var labels = [snapshot.isLastRead ? "上次读取" : edition]
        labels.append(review.edition?.enhanced == true ? "AI 整理" : "本机材料")
        if review.edition?.partial == true { labels.append("部分覆盖") }
        if review.edition?.materials.chapterVerified == false { labels.append("范围待核对") }
        if !actions.editable { labels.append("只读") }
        if snapshot.isLastRead { return labels.joined(separator: " · ") }
        let state = snapshot.active && !review.previous ? review.chapter.flatMap { session.organization.status(for: $0) } : nil
        if snapshot.outdated || state == .needsUpdate { labels.append("需更新") }
        switch state {
        case .running: labels.append("整理中")
        case .failed: labels.append("可重试")
        case .authorizationRequired: labels.append("待授权重试")
        default: break
        }
        return labels.joined(separator: " · ")
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            tab("脑图", icon: "point.3.connected.trianglepath.dotted", id: "map.diagram", active: !showingOutline) {
                selection = nil
                showingOutline = false
            }
            tab("大纲", icon: "list.bullet", id: "map.outline", active: showingOutline) {
                selection = nil
                showingOutline = true
            }
            if !showingOutline {
                Button { selection = .index } label: {
                    Label("关系与提炼", systemImage: "link")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }.accessibilityIdentifier("map.index")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func tab(_ text: String, icon: String, id: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: icon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 8).frame(minHeight: 44)
                .background(.blue.opacity(active ? 0.11 : 0), in: .rect(cornerRadius: 10))
        }
        .foregroundStyle(active ? Color.accentColor : .secondary)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func perform(_ intent: ChapterMapIntent, in scene: ChapterMapScene) {
        guard !activity else { return }
        switch intent {
        case .select(let target): selection = target
        case .move(let node, let offset): commit(.offset(node, offset))
        case .toggle(let node, let expanded):
            if case .section(let key) = node, !scene.map.canAdjustSection(key) {
                temporary[node] = expanded
            } else if !scene.map.canEdit {
                temporary[node] = expanded
            } else {
                commit(.expanded(node, expanded))
            }
        }
    }

    private func commit(_ change: ChapterMapChange) {
        guard actions.editable, !activity else { return }
        activity = true
        Task {
            defer { activity = false }
            do { try await save(change) }
            catch { failed = true }
        }
    }
}

/// 仅记录选中标识。每次从当前投影找回正文，书章或版次变更后不沿用旧对象。
private struct ChapterMapInspector: View {
    let scene: ChapterMapScene
    let selection: ChapterMapSelection
    let actions: OrganizationActions
    let select: (ChapterMapSelection?) -> Void
    let perform: (ChapterMapIntent) -> Void

    var body: some View {
        List {
            Button("返回脑图", systemImage: "chevron.left") { select(nil) }
                .accessibilityIdentifier("map.back")
            switch selection {
            case .index: index
            case .node(let node): details(node)
            case .relation(let key):
                if let link = scene.layout.relations.first(where: { $0.id == key }),
                   let relation = scene.map.relations.first(where: { $0.id == key }) {
                    Section("\(link.origin.mapLabel) · \(link.name)") {
                        endpoint(link.from)
                        Label(link.name, systemImage: link.directed ? "arrow.down" : "arrow.up.arrow.down")
                        endpoint(link.to)
                        if let reason = relation.suggestion?.reason { Text("AI 依据 · \(reason)") }
                        if relation.needsReview { Text("依据待核对").foregroundStyle(.orange) }
                    }
                } else { unavailable }
            case .summary(let id):
                if let item = scene.summaries[id], let text = item.text {
                    Section(item.decision == nil ? "AI 摘要" : "我的修订") {
                        Text(item.original.title).font(.headline)
                        Text(text)
                        if item.needsReview { Text("依据待核对").foregroundStyle(.orange) }
                        ForEach(item.original.cardIDs, id: \.self) { endpoint($0) }
                    }
                } else { unavailable }
            case .supplement(let id):
                if let item = scene.map.suggestions.first(where: { $0.id == id }) {
                    Section("AI 补充 · 待采纳") {
                        Text(item.title).font(.headline)
                        Text(item.summary)
                        if let source = scene.map.sections.first(where: { $0.id == item.sectionID })?.source,
                           let anchor = item.anchors.first {
                            Button("回原文 · 第 \(anchor.page.index + 1) 页") { actions.locate(.passage(source, anchor)) }
                        }
                    }
                } else { unavailable }
            }
        }
    }

    private var unavailable: some View { Text("这项材料已变化，请返回脑图重新选择。") }

    @ViewBuilder private var index: some View {
        Section("关系") {
            if scene.layout.relations.isEmpty { Text("当前展开的卡片之间还没有关系。") }
            ForEach(scene.layout.relations) { link in
                Button { select(.relation(link.id)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(link.origin.mapLabel) · \(link.name)").font(.headline)
                        Text(name(link.from) + (link.directed ? " → " : " ↔ ") + name(link.to))
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        Section("提炼与补充") {
            let summaries = scene.map.summaries.filter { $0.text != nil }
            if summaries.isEmpty && scene.map.suggestions.isEmpty { Text("本章还没有可查看的提炼或补充。") }
            ForEach(summaries) { summary in
                Button("\(summary.decision == nil ? "AI 摘要" : "我的修订") · \(summary.original.title)") {
                    select(.summary(summary.id))
                }
            }
            ForEach(scene.map.suggestions) { supplementButton($0) }
        }
        Section("浏览分支") {
            ForEach(scene.layout.branches, id: \.to) { branch in
                switch branch.to {
                case .card(let id): endpoint(id)
                case .section(let key):
                    if let section = scene.sections[key] {
                        Button(section.title) { select(.node(branch.to)) }.font(.headline)
                    }
                case .group(let id):
                    if let group = scene.groups[id] {
                        Button(group.title) { select(.node(branch.to)) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func details(_ node: ChapterMap.Node) -> some View {
        if let expanded = scene.expanded[node] {
            Button(expanded ? "折叠分支" : "展开分支") {
                perform(.toggle(node, !expanded))
                select(nil)
            }
        }
        switch node {
        case .section(let key):
            if let section = scene.sections[key] {
                Text(section.title).font(.title2.bold())
                Button("回原文 · \(Chapter(title: "", pages: key.source.pages).pageLabel)") {
                    actions.locate(.section(key.source))
                }.accessibilityIdentifier("map.source")
                ForEach(scene.supplements[section.id] ?? []) { supplementButton($0) }
            } else { unavailable }
        case .group(let id):
            if let group = scene.groups[id] {
                Text(group.title).font(.title2.bold())
                if scene.summaries[id]?.text != nil {
                    Button("查看 AI 提炼与原卡") { select(.summary(id)) }
                }
                ForEach(group.cardIDs, id: \.self) { endpoint($0) }
            } else { unavailable }
        case .card(let id):
            if let card = scene.map[id] {
                if let title = card.original.customTitle { Text(title).font(.title2.bold()) }
                Button("回原文 · 第 \(card.source.page.index + 1) 页") { actions.locate(.card(card.original)) }
                    .accessibilityIdentifier("map.source")
                if card.entry.needsReview { Text("归属待核对").foregroundStyle(.orange) }
                if let quote = card.source.text?.quote { Section("原书摘录") { Text(quote) } }
                if let note = card.original.note { Section("我的备注") { Text(note) } }
                if let item = card.original.acceptedSupplement { Section("AI 补充 · 已采纳") { Text(item.summary) } }
                ForEach(card.original.attachments, id: \.id) { copy in
                    Button("我的手写 · 第 \(copy.page.index + 1) 页") { actions.locate(.attachment(card.original, copy)) }
                }
                ForEach(scene.layout.relations.filter { $0.from == id || $0.to == id }) { link in
                    Button("\(link.origin.mapLabel) · \(link.name)") { select(.relation(link.id)) }
                }
            } else { unavailable }
        }
    }

    private func name(_ id: UUID) -> String {
        guard let card = scene.map[id] else { return "来源已变化" }
        return "第 \(card.source.page.index + 1) 页 · \(card.original.customTitle ?? card.source.title)"
    }

    @ViewBuilder private func endpoint(_ id: UUID) -> some View {
        if scene.map[id] != nil { Button(name(id)) { select(.node(.card(id))) } }
        else { unavailable }
    }

    private func supplementButton(_ item: OrganizationItem) -> some View {
        Button("AI 补充 · \(item.title)") { select(.supplement(item.id)) }
    }
}
