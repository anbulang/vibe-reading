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
    let edit: (ChapterMapDraft) -> Void
    @ViewBuilder let outline: (ChapterMapReview, ChapterMapControls) -> Outline

    @State private var temporary: [ChapterMap.Node: Bool] = [:]
    @State private var prepared: (request: ChapterMapRequest, review: ChapterMapReview, scene: ChapterMapScene?)?
    @State private var input = ChapterMapInteraction()
    @State private var path: [ChapterMapSelection] = []
    @State private var failed = false

    private var request: ChapterMapRequest {
        .init(generation: generation, diagram: !showingOutline, supplements: session.cloudSettings.supplementsEnabled,
              temporary: temporary)
    }

    var body: some View {
        VStack(spacing: 0) {
            modes
            Divider()
            if let prepared, prepared.request == request
                || (path.isEmpty && prepared.request.canKeepOutline(whileLoading: request)) {
                let review = prepared.review
                let controls = ChapterMapControls(actions: actions, show: { path.append($0) }, edit: {
                    guard actions.editable, !activity else { return }
                    edit(ChapterMapDraft($0, map: review.map, generation: prepared.request.generation))
                }, commit: commit, toggle: { perform(.toggle($0, $1), in: review.map) })
                if let selection = path.last {
                    ChapterMapInspector(review: review, selection: selection, session: session, controls: controls,
                                        backLabel: path.count > 1 ? "返回上一步" : (showingOutline ? "返回大纲" : "返回脑图"),
                                        back: { _ = path.popLast() })
                        .id(selection)
                } else if showingOutline {
                    outline(review, controls).disabled(prepared.request != request)
                } else if let scene = prepared.scene {
                    ChapterMapCanvas(scene: scene, review: review, input: $input) { perform($0, in: scene.map) }
                        .id(request)
                }
            } else {
                ProgressView("正在排布章节…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: request) {
            let key = request
            guard key != prepared?.request else { return }
            let (review, scene) = await Task.detached(priority: .userInitiated) { [snapshot] in
                let map = snapshot.chapterMap(supplements: key.supplements).previewing(key.temporary)
                return (ChapterMapReview(map), key.diagram ? ChapterMapScene(map: map) : nil)
            }.value
            guard !Task.isCancelled else { return }
            prepared = (key, review, scene)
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
                heading
                ViewThatFits(in: .horizontal) {
                    tabs
                    tabs.labelStyle(.titleOnly)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(snapshot.review.edition?.materials.chapter ?? "章节结构").font(.headline).lineLimit(1)
            Text(status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                tab("脑图", icon: "point.3.connected.trianglepath.dotted", id: "map.diagram", active: !showingOutline) {
                    path = []
                    showingOutline = false
                }
                tab("大纲", icon: "list.bullet", id: "map.outline", active: showingOutline) {
                    path = []
                    showingOutline = true
                }
            }
            .background(.secondary.opacity(0.10), in: .rect(cornerRadius: 12))
            if !showingOutline {
                Button { path = [.index] } label: {
                    Label("关系与提炼", systemImage: "link")
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("map.index")
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func tab(_ text: String, icon: String, id: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: icon)
                .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: 10).fill(.background).padding(3)
                    }
                }
                .contentShape(Rectangle())
        }
        .foregroundStyle(active ? Color.primary : .secondary)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func perform(_ intent: ChapterMapIntent, in map: ChapterMap) {
        guard !activity else { return }
        switch intent {
        case .select(let target): path = [target]
        case .move(let node, let offset): commit(.offset(node, offset))
        case .toggle(let node, let expanded):
            if case .section(let key) = node, !map.canAdjustSection(key) {
                temporary[node] = expanded
            } else if !map.canEdit {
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
            do {
                try await save(change)
                switch change {
                case .remove, .removeTheme, .decide(_, .rejected): _ = path.popLast()
                default: break
                }
            }
            catch { failed = true }
        }
    }
}
