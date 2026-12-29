import SwiftUI

private extension OrganizationCoordinator.Status {
    var label: String {
        switch self {
        case .running: "整理中"
        case .needsUpdate: "需更新"
        case .failed: "可重试"
        case .authorizationRequired: "待授权重试"
        case .local: "本机材料"
        case .ready: "已整理"
        case .partial: "部分整理"
        }
    }

    var icon: String {
        switch self {
        case .running: "hourglass"
        case .authorizationRequired: "lock.circle"
        case .needsUpdate, .failed: "arrow.clockwise.circle"
        case .ready, .local, .partial: "checkmark.circle"
        }
    }
}

struct OrganizationPrompt: View {
    let chapter: Chapter
    let status: OrganizationCoordinator.Status?
    let compact: Bool
    let current: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                Image(systemName: status?.icon ?? "sparkles").font(.title3)
                if !compact {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("输出").font(.subheadline.weight(.medium))
                        if let status {
                            Text(current ? status.label : "第 \(chapter.id + 1) 页起 · \(status.label)")
                                .font(.caption).lineLimit(1)
                        }
                    }
                }
            }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .foregroundStyle(status == .failed ? Color.orange : .accentColor)
        .accessibilityLabel("输出")
        .accessibilityValue("\(chapter.title)，\(chapter.pageLabel)，\(status?.label ?? "查看材料")")
        .accessibilityIdentifier("reader.output")
    }
}

struct OrganizationOutput: View {
    let session: ReaderSession
    let route: OrganizationRoute?
    let select: (OrganizationRoute) -> Void
    let showSettings: () -> Void
    let showReader: () -> Void
    @State private var home: OutputHome?
    @State private var failed = false
    @State private var reload = 0

    var body: some View {
        Group {
            if let destination = route ?? home?.single {
                OrganizationDetail(session: session, route: destination, select: select, showReader: showReader,
                                   showSettings: showSettings)
                    .id(destination)
                    .safeAreaInset(edge: .top) {
                        if let home, !home.unavailable.isEmpty {
                            Text("以下材料暂时无法读取：\(home.unavailable.joined(separator: "、"))")
                                .font(.footnote).foregroundStyle(.orange).padding(.horizontal)
                        }
                    }
            } else if let home {
                OutputHomeView(home: home, resume: session.book != nil, select: select, read: showReader)
            } else if failed {
                ContentUnavailableView {
                    Label("暂时无法读取输出", systemImage: "exclamationmark.circle")
                } actions: { Button("重新读取") { reload += 1 } }
            } else {
                ProgressView("正在读取材料…")
            }
        }
        .navigationTitle("输出")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if route == nil && home?.single == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("设置", systemImage: "gearshape", action: showSettings)
                        .disabled(!session.canNavigate)
                }
            }
        }
        .task(id: reload) {
            guard route == nil else { return }
            failed = false
            do { home = try await session.library.outputHome() }
            catch is CancellationError {}
            catch { failed = true }
        }
    }
}

private struct OrganizationDetail: View {
    let session: ReaderSession
    let route: OrganizationRoute
    let select: (OrganizationRoute) -> Void
    let showReader: () -> Void
    let showSettings: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var lesson: OutputSession?
    @State private var opening = true
    @State private var materials = false
    @State private var visit = OutputMaterialVisit()
    @State private var outputFailed = false
    @State private var previous = false
    @State private var display = OrganizationOutputState()
    @State private var showingOutline = false
    @State private var warning: String?
    @State private var activity = false
    @State private var refresh = 0
    @State private var notice: String?
    @State private var editor: ChapterMapDraft?

    private struct Load: Equatable {
        let previous: Bool
        let refresh: Int
        let active: Bool
        let revision: UUID?
        let cards: ChapterCards?
        let supplements: Bool
    }

    private var active: Bool { session.book?.id == route.bookID }
    private var load: Load {
        .init(previous: previous, refresh: refresh, active: active,
              revision: active ? session.organization.archive?.origin.revision : nil,
              cards: active ? session.record.cards : nil, supplements: session.cloudSettings.supplementsEnabled)
    }

    var body: some View {
        Group {
            if let lesson, !materials {
                OutputWorkspace(session: lesson) {
                    visit.requestedPrevious = false
                    lesson.surface.text.resignFirstResponder()
                    materials = true
                }
            } else if opening && lesson == nil {
                ProgressView("正在准备章节…")
            } else if display.failed {
                ContentUnavailableView {
                    Label("材料暂时无法读取", systemImage: "exclamationmark.circle")
                } description: { Text("请核对本机书籍、目录和整理存档。原文件已保留。") }
                actions: { Button("重新读取") { refresh += 1 } }
            } else if let snapshot = display.snapshot, snapshot.review.previous == previous {
                detail(snapshot)
                    .onChange(of: display.generation, initial: true) {
                        guard materials, let lesson, lesson.scope == OutputScope(snapshot.review),
                              let hint = visit.take() else { return }
                        lesson.reference(hint)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let lesson, !lesson.recorder.state.idle {
                            OutputRecordingControls(session: lesson)
                        }
                        if outputFailed {
                            HStack {
                                Text("暂时无法读取讲解，已保留原文件。").font(.footnote)
                                Button("重试") { refresh += 1 }.frame(minHeight: 44)
                            }.foregroundStyle(.orange)
                        }
                        if snapshot.isLastRead {
                            HStack {
                                Label("上次读取 · 只读", systemImage: "exclamationmark.circle")
                                Spacer()
                                Button("重新读取") { refresh += 1 }
                                    .frame(minHeight: 44).accessibilityIdentifier("organization.reload")
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal).background(.bar)
                        }
                    }
            } else { ProgressView("正在核对原书…") }
        }
        .sheet(item: $editor) { draft in
            ChapterMapEditor(draft: draft, display: display, active: active,
                             reload: { refresh += 1 }) { input in
                guard active, let change = input.change(in: display), let snapshot = display.snapshot else {
                    throw OrganizationStoreError.outdated
                }
                try await saveMap(change, from: snapshot, generation: input.generation)
            }
        }
        .disabled(activity)
        .navigationBarBackButtonHidden(activity || lesson != nil)
        .toolbar {
            if let lesson {
                ToolbarItem(placement: .topBarLeading) {
                    if materials {
                        Button("返回讲解", systemImage: "chevron.left") {
                            previous = false
                            materials = false
                        }.accessibilityIdentifier("output.return").disabled(activity)
                    } else {
                        Button("返回", systemImage: "chevron.left") {
                            Task { if await lesson.commit(.leave) { dismiss() } }
                        }.accessibilityIdentifier("output.back").disabled(lesson.busy || activity)
                    }
                }
            }
            if lesson == nil || materials {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("设置", systemImage: "gearshape") {
                        Task { if await canLeave() { showSettings() } }
                    }.disabled(!session.canNavigate || activity)
                }
            }
        }
        .onChange(of: phase) {
            if phase == .background { lesson?.background() }
            if phase == .active { lesson?.resume() }
        }
        .onDisappear {
            guard let lesson, !lesson.recorder.state.idle || lesson.draft.status == .pending else { return }
            Task { await lesson.commit(.leave) }
        }
        .overlay { if activity { ProgressView().padding().background(.regularMaterial, in: Circle()) } }
        .task(id: load) { [key = load] in
            guard !Task.isCancelled, key == load else { return }
            let token = display.begin()
            do {
                let latest = try await session.outputSnapshot(route, previous: key.previous)
                guard !Task.isCancelled, key == load else { return }
                let preparing = !key.previous && !latest.readOnly
                let referencing = lesson != nil && (!key.previous || (materials && visit.requestedPrevious == true))
                var guide: OutputGuide?
                if latest.review.edition != nil, preparing || referencing {
                    guide = await Task.detached(priority: .userInitiated) {
                        OutputGuide(snapshot: latest, supplements: key.supplements)
                    }.value
                    guard !Task.isCancelled, key == load else { return }
                }
                display.receive(latest, for: token)
                guard display.generation == token else { return }
                visit.loaded = guide?.hint(nil)
                if preparing, let guide {
                    await prepareLesson(latest, guide: guide, key: key)
                }
                if !Task.isCancelled, key == load { opening = false }
            } catch {
                guard !Task.isCancelled, key == load else { return }
                opening = false
                display.fail(token, previous: key.previous)
            }
        }
        .alert("请核对材料", isPresented: Binding(get: { warning != nil || display.showWarning }, set: {
            if !$0 { warning = nil; display.showWarning = false }
        })) {
            Button("重新读取") { refresh += 1 }
            Button("知道了", role: .cancel) {}
        } message: {
            Text(warning ?? (display.mapAwaitingRead
                ? "调整已保存，暂时无法刷新。重新读取成功前只能浏览上次读取的材料。"
                : "未能刷新，仍显示上次读取的材料。重新读取成功前只能浏览。"))
        }
    }

    private func prepareLesson(_ snapshot: OrganizationSnapshot, guide: OutputGuide, key: Load) async {
        let scope = OutputScope(snapshot.review)
        let legacy = snapshot.review.chapter == nil
        do {
            if let lesson {
                guard lesson.scope == scope else { throw OutputStoreError.outdated }
                lesson.replaceGuide(guide, legacy: legacy)
            } else {
                let archive = try await session.library.loadOutput(scope)
                guard !Task.isCancelled, key == load, !legacy || !archive.takes.isEmpty else { return }
                lesson = try OutputSession(library: session.library, archive: archive, guide: guide, legacy: legacy)
            }
            outputFailed = false
        } catch {
            guard !Task.isCancelled, key == load else { return }
            outputFailed = true
        }
    }

    private func canLeave() async -> Bool {
        guard let lesson else { return true }
        guard await lesson.commit(.leave) else {
            previous = false
            materials = false
            return false
        }
        return true
    }

    private func saveMap(_ change: ChapterMapChange, from snapshot: OrganizationSnapshot, generation: UUID) async throws {
        guard active, snapshot.editable, display.canPersist(generation) else { throw OrganizationStoreError.outdated }
        let result = try await session.editMap(change, from: snapshot)
        if display.mapDidSave(result, from: generation) { refresh += 1 }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !activity else { return }
        activity = true
        Task {
            defer { activity = false }
            do { try await action() }
            catch let error as LibraryError { warning = error.localizedDescription }
            catch is OrganizationStoreError {
                warning = "原书、原卡、笔迹或材料已变化。请重新核对，必要时重新整理。"
            }
            catch { warning = "未能完成操作，请检查本机文件和可用空间，再试一次。" }
        }
    }

    @ViewBuilder private func detail(_ snapshot: OrganizationSnapshot) -> some View {
        let review = snapshot.review
        let generation = display.generation
        let editable = active && snapshot.editable && display.canPersist(generation)
        let actions = OrganizationActions(editable: editable, locate: { location in
            perform {
                guard await canLeave() else { return }
                try await session.openSource(location, from: snapshot)
                showReader()
            }
        }, save: { change in
            perform {
                guard editable, display.canPersist(generation) else { throw OrganizationStoreError.outdated }
                try await session.review(change, in: review)
                switch change {
                case .supplement: notice = "已收录到本章卡片"
                case .ink(let candidate, _, _):
                    display.finishInk(candidate, in: review)
                    notice = "已收录到本章卡片"
                case .ignore(let candidate):
                    display.finishInk(candidate, in: review)
                    notice = "已忽略，原页笔迹保留"
                default: break
                }
                refresh += 1
            }
        })
        if review.edition != nil {
            ChapterMapWorkspace(snapshot: snapshot, generation: generation, session: session, actions: actions,
                                showingOutline: $showingOutline, activity: $activity,
                                save: { change in
                try await saveMap(change, from: snapshot, generation: generation)
            }, reload: { refresh += 1 }, edit: { editor = $0 }) { content, controls in
                outline(snapshot, actions: actions, content: content, controls: controls)
            }
            .id(review.archive.origin.entryID)
        } else {
            outline(snapshot, actions: actions)
        }
    }

    private func outline(_ snapshot: OrganizationSnapshot, actions: OrganizationActions,
                         content: ChapterMapReview? = nil, controls: ChapterMapControls? = nil) -> some View {
        let review = snapshot.review
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header(snapshot)
                if let notice { Label(notice, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.green) }
                if let content, let controls {
                    ForEach(content.outline) { branch in
                        OrganizationSection(session: session, review: content, branch: branch, controls: controls)
                    }
                    if active && snapshot.editable, let chapter = review.chapter {
                        OrganizationHandwriting(session: session, chapter: chapter, cards: snapshot.cards,
                                                generation: display.generation, display: $display, actions: actions)
                            .disabled(!actions.editable)
                    } else if active && snapshot.isLastRead && !review.previous {
                        OrganizationInkRecovery(drafts: display.retainedInkDrafts)
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func header(_ snapshot: OrganizationSnapshot) -> some View {
        let review = snapshot.review
        let generation = display.generation
        let materials = review.edition?.materials
        let chapter = review.chapter
        let state = active ? chapter.flatMap { session.organization.status(for: $0) } : nil
        let old = materials != nil && !review.canEdit
        let range = Chapter(title: "", pages: review.pages).pageLabel
        return VStack(alignment: .leading, spacing: 10) {
            Text(review.book.title).font(.subheadline).foregroundStyle(.secondary)
            Text(materials?.chapter ?? chapter?.title ?? "章节材料").font(.title.bold())
            Text("\(range) · 材料预览").foregroundStyle(.secondary)
            if old && !snapshot.isLastRead {
                if review.usesLiveCards {
                    Text("目录已变动，本章显示现有原卡。重新整理后可编辑。").foregroundStyle(.orange)
                } else {
                    Text(previous ? "上一版 · 只读" : "旧目录 · 只读").foregroundStyle(.orange)
                }
            }
            if snapshot.readOnly && !snapshot.isLastRead { Text("目录或阅读记录无法恢复，仅可回看。").foregroundStyle(.orange) }
            if !snapshot.isLastRead && (snapshot.outdated || state == .needsUpdate) {
                Text("材料或设置有变化，请重新整理。卡片内容以现有原卡为准。").foregroundStyle(.orange)
            }
            if !previous && !snapshot.isLastRead {
                if state == .running { ProgressView("整理中，可以继续阅读") }
                if state == .authorizationRequired {
                    Text("本机材料已保留。请在设置中重新允许章末 AI 整理，再回到这里手动重试。")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("organization.reauthorize")
                } else if state == .failed || (state == nil && review.record?.status == .retry) {
                    Text(session.organization.errors[route.pages].flatMap { active ? $0 : nil }
                         ?? "上次整理未完成，已保留可用材料。").foregroundStyle(.orange)
                }
                if materials == nil && state != .running { Text("本章还没有材料，可手动整理。") }
            }
            if let edition = review.edition {
                if edition.enhanced {
                    Text(edition.partial ? "AI 仅整理了部分材料，未覆盖的内容请查原卡。"
                         : "AI 只参考部分原文与有来源的材料，请核对依据。")
                } else { Text("本机材料 · 原文与原卡保存在 iPad 上") }
                if !edition.materials.chapterVerified { Text("章节范围待核对，当前仅作本机整理。").foregroundStyle(.orange) }
            }
            if review.record?.previous != nil {
                Button(previous ? "查看最新版" : "查看上一版") {
                    previous.toggle()
                    if self.materials { visit.requestedPrevious = previous }
                    notice = nil
                }.frame(minHeight: 44).accessibilityIdentifier("organization.previous")
            }
            if !active && !snapshot.readOnly {
                Button("切换到本书以核对或重整") {
                    perform {
                        guard display.canPersist(generation) else { throw OrganizationStoreError.outdated }
                        try await session.activateOutput(review)
                    }
                }.buttonStyle(.borderedProminent)
            } else if active, snapshot.canOrganize, state != .authorizationRequired, let chapter {
                let grant = session.cloudSettings.organizationAuthorization
                let label = state == .failed ? "重试" : (materials == nil ? "整理本章" : "重新整理")
                Button(grant != nil ? "\(label) · 联网发送文字" : "\(label) · 仅本机") {
                    perform {
                        guard display.canPersist(generation) else { throw OrganizationStoreError.outdated }
                        try await session.activateOutput(review)
                        guard display.canPersist(generation), grant == session.cloudSettings.organizationAuthorization
                        else { throw OrganizationStoreError.outdated }
                        guard session.organize(chapter, manual: true) != nil else { throw LibraryError.busy }
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(state == .running).accessibilityIdentifier("organization.retry")
            }
            if !previous {
                ForEach(review.archive.records.filter {
                    $0.latest.materials.pages != review.pages && $0.latest.materials.pages.overlaps(review.pages)
                }, id: \.latest.materials.pages) { other in
                    let index = other.latest.materials
                    let range = Chapter(title: index.chapter, pages: index.pages)
                    Button("回看 \(index.chapter) · \(range.pageLabel)") {
                        perform {
                            guard await canLeave() else { return }
                            select(.init(bookID: index.bookID, pages: index.pages, entryID: review.archive.origin.entryID))
                        }
                    }
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
