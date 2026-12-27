import SwiftUI

// 并排阅读沿用原宽度。窄屏从原文找卡时，卡片靠在点选行的另一端，保留整行菜单空间。
struct CardPanelLayout {
    let wide: Bool
    let width: CGFloat
    var height: CGFloat?
    var alignment = Alignment.trailing
    var insets = UIEdgeInsets.zero

    static func panelWidth(in width: CGFloat) -> CGFloat {
        min(width, min(420, max(320, width * 0.35)))
    }

    init(size: CGSize, visible: Bool, markY: CGFloat?) {
        wide = size.width >= 960
        width = Self.panelWidth(in: size.width)
        guard visible, !wide else { return }
        guard let markY else { insets.right = width; return }
        let space = min(420, size.height * 0.4)
        height = space
        if markY < 0.5 {
            alignment = .bottomTrailing
            insets.bottom = space
        } else {
            alignment = .topTrailing
            insets.top = space
        }
    }
}

struct ReadingSaveRetry: View {
    let session: ReaderSession
    @State private var retrying = false

    var body: some View {
        Button {
            guard !retrying else { return }
            retrying = true
            Task {
                await session.retry()
                retrying = false
            }
        } label: {
            Label(retrying ? "正在重试保存…" : "阅读记录未保存，点此重试",
                  systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                .frame(minHeight: 44)
        }
        .disabled(retrying || !session.canNavigate)
        .foregroundStyle(.orange)
        .accessibilityIdentifier("reader.retry")
    }
}

struct ReaderScreen: View {
    @Environment(\.scenePhase) private var phase
    #if DEBUG
    @State private var session = DebugFixture.current?.makeSession() ?? ReaderSession()
    #else
    @State private var session = ReaderSession()
    #endif

    private typealias Page = ReaderDestination

    private enum Window: Identifiable {
        case chapters, settings
        var id: Self { self }
    }

    @State private var started = false
    @State private var readerHost = PDFReaderHost()
    @State private var path: [Page] = []
    @State private var window: Window?

    var body: some View {
        Group {
            if started {
                NavigationStack(path: $path) {
                    LibraryView(session: session, showSettings: openSettings, showOutput: {
                        path.append(.output(nil))
                    }) { path = [.reading] }
                        .navigationDestination(for: Page.self, destination: destination)
                }
            } else {
                ProgressView("正在恢复阅读…")
            }
        }
        .sheet(item: $window) { window in
            ManagementWindow {
                switch window {
                case .settings:
                    ReaderSettingsView(settings: session.cloudSettings)
                case .chapters:
                    if let book = session.book { ChapterManager(session: session, book: book) }
                }
            }
        }
        .task {
            guard !started else { return }
            await restore()
            // 恢复结束后再建立初始页面，避免续读时闪现空书库。
            if session.book != nil { path = [.reading] }
            started = true
        }
        .onChange(of: phase) { _, value in
            if value != .active { session.saveBeforeSuspension() }
        }
        .onChange(of: session.book?.id) {
            if session.book == nil { readerHost.clear() }
        }
        .onChange(of: session.tools.current) {
            session.syncPreferences()
            #if DEBUG
            if session.tools.current == .lasso { DebugFixture.current?.sampleLoop(session) }
            #endif
        }
        .onChange(of: session.tools.color) { session.syncPreferences() }
        .onChange(of: session.showsSidebar) { _, open in
            if !open && session.activeCardID != nil { session.closeConversation() }
            session.syncPreferences()
        }
        .alert("阅读提示", isPresented: Binding(
            get: { started && window == nil && (path.isEmpty || path.last == .reading) && session.message != nil },
            set: { if !$0 { session.message = nil } }
        )) {
            Button("知道了", role: .cancel) { session.message = nil }
        } message: { Text(session.message ?? "") }
    }

    private func restore() async {
        #if DEBUG
        if let fixture = DebugFixture.current { await fixture.prepare(session); return }
        #endif
        await session.restore()
    }

    @ViewBuilder private func destination(_ page: Page) -> some View {
        switch page {
        case .output(let route):
            OrganizationOutput(session: session, route: route, select: { path.showOutput($0) },
                               showSettings: openSettings, showReader: { path = [.reading] })
        case .reading:
            if let book = session.book {
                readingPage(book)
                    .navigationBarBackButtonHidden()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .editCard(let id):
            if let card = session.record.cards[id] {
                CardEditor(session: session, card: card)
                    .onAppear { session.tools.activity = .editing }
                    .onDisappear {
                        if session.tools.activity == .editing { session.tools.activity = .idle }
                    }
            }
        }
    }

    private func readingPage(_ book: Book) -> some View {
        VStack(spacing: 0) {
            header(book)
            if session.saveFailed {
                ReadingSaveRetry(session: session)
            } else if session.readOnly {
                Text("阅读记录无法恢复 · 只读").font(.footnote).padding(6)
            }
            Divider()
            content(book)
        }
        .overlay {
            if session.busy {
                ProgressView("正在打开…")
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 18))
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 6) {
                RemovalBanner(session: session)
                if let toast = session.toast {
                    Text(toast).font(.callout).padding(12).background(.regularMaterial, in: Capsule())
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("reader.notice")
                }
            }
            .padding(.top, 64)
        }
        .disabled(session.busy)
        .navigationDestination(isPresented: Binding(
            get: { session.cloudConfirmation != nil },
            set: { if !$0 { session.cloudConfirmation = nil } }
        )) {
            CloudConfirmationView(session: session)
        }
    }

    private func prepareToLeaveReader() {
        session.controller?.view.window?.endEditing(true)
        session.controller?.selection.cancel()
        session.controller?.captureState()
    }

    private func showOutput(_ chapter: Chapter) {
        guard session.canNavigate, session.attachmentPreview == nil, let book = session.book else { return }
        prepareToLeaveReader()
        let archive = session.organization.archive
        let entry = archive?.contents.bookID == book.id ? archive?.origin.entryID : nil
        path.showOutput(.init(bookID: book.id, pages: chapter.pages, entryID: entry))
    }

    private func openSettings() {
        if path.last == .reading {
            guard session.canNavigate, session.attachmentPreview == nil else { return }
            prepareToLeaveReader()
        }
        window = .settings
    }

    private func libraryButton(compact: Bool) -> some View {
        Button {
            prepareToLeaveReader()
            session.controller?.stop()
            path.removeAll()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.body.weight(.semibold))
                if compact {
                    Image(systemName: "books.vertical")
                } else {
                    Text("书库").font(.body.weight(.medium))
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("书库")
        .accessibilityIdentifier("library.open")
        .disabled(!session.canNavigate || session.attachmentPreview != nil)
    }

    private func header(_ book: Book) -> some View {
        ViewThatFits(in: .horizontal) {
            bar(book, compact: false).padding(.horizontal, 16)
            bar(book, compact: true)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, 4)
        }
        .frame(minHeight: 58)
        .background(Color(uiColor: .systemBackground))
    }

    private func bar(_ book: Book, compact: Bool) -> some View {
        HStack(spacing: compact ? 0 : 12) {
            libraryButton(compact: compact)
            Menu {
                Button("管理章节", systemImage: "list.bullet.rectangle") {
                    prepareToLeaveReader()
                    window = .chapters
                }
                .accessibilityIdentifier("chapters.manage")
                .disabled(!session.canManageChapters)
                if let chapter = session.chapter {
                    Button("查看本章材料", systemImage: "rectangle.stack") { showOutput(chapter) }
                        .disabled(session.attachmentPreview != nil)
                        .accessibilityIdentifier("organization.current")
                    let status = session.organization.status(for: chapter)
                    if status != .authorizationRequired {
                        Button(session.cloudSettings.organizationAuthorization == nil ? "在本机整理本章" : "用 AI 整理本章",
                               systemImage: "sparkles") {
                            session.organize(chapter, manual: true)
                        }
                        .accessibilityIdentifier("organization.manual")
                        .disabled(!session.canManageChapters || status == .running)
                    }
                }
                Section(book.title) {
                    ForEach(book.chapters) { chapter in
                        Button {
                            session.controller?.go(toPage: chapter.pages.lowerBound)
                        } label: {
                            if chapter.id == session.chapter?.id {
                                Label(chapter.title, systemImage: "checkmark")
                            } else { Text(chapter.title) }
                        }
                        .accessibilityIdentifier("chapters.jump.\(chapter.id + 1)")
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "book").font(.title2).foregroundStyle(Color.accentColor)
                    if !compact {
                        Text(session.chapter?.title ?? book.title).lineLimit(1).frame(maxWidth: 320, alignment: .leading)
                    }
                    if !compact { Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(.secondary) }
                }
                .foregroundStyle(Color(uiColor: .label)).frame(minWidth: 44, minHeight: 44)
            }
            .disabled(!session.canNavigate || session.attachmentPreview != nil)
            .accessibilityLabel("目录")
            .accessibilityIdentifier("book.chapters")
            Spacer(minLength: compact ? 0 : 4)
            if session.canReportSaved {
                ViewThatFits(in: .horizontal) {
                    Text(compact ? "✓" : "已保存")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityLabel("已保存")
                        .accessibilityIdentifier("reader.saved")
                    // 极窄窗口优先保留页码、输出和手写工具的点击区域。
                    if compact { Color.clear.frame(width: 0, height: 0) }
                }
            }
            modePicker(compact: compact)
            PageJumpButton(session: session, book: book, compact: compact)
            if let chapter = session.outputChapter {
                OrganizationPrompt(chapter: chapter, status: session.organization.status(for: chapter),
                                   compact: compact, current: chapter == session.chapter) {
                    showOutput(chapter)
                }
                .disabled(!session.canNavigate || session.attachmentPreview != nil)
            }
            Button {
                session.controller?.selection.cancel()
                if session.viewingCitation { session.viewingCitation = false }
                else { session.showsSidebar.toggle() }
            } label: {
                Image(systemName: "sidebar.right").font(.title3).frame(width: 44, height: 44)
            }
            .disabled(!session.canNavigate)
            .accessibilityLabel("本章卡片").accessibilityIdentifier("cards.toggle")
        }
    }

    private func modePicker(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach([PenMode.select, .write], id: \.self) { mode in
                let selected = session.tools.mode == mode
                let name = mode == .select ? "选文" : "书写"
                Button {
                    session.controller?.selection.cancel()
                    if session.tools.current == .lasso { session.cancelAttachment() }
                    session.tools.choose(mode == .select ? .select : session.tools.lastInk)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode == .select ? "text.cursor" : "pencil")
                        if !compact { Text(name) }
                    }
                    .padding(.horizontal, compact ? 0 : 12)
                    .frame(minWidth: 44,minHeight: 38)
                    .background(selected ? Color.accentColor.opacity(0.11) : .clear, in: .rect(cornerRadius: 9))
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    .frame(minHeight: 44)
                }
                .accessibilityLabel(name).accessibilityIdentifier(mode == .select ? "mode.select" : "mode.write")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .disabled(session.tools.activity == .drawing || session.tools.activity == .lasso || session.readOnly)
        // 笔种跟随浮动工具条。旧面板收起时不能清掉刚打开的笔种菜单。
        .popover(item: Binding(
            get: { session.tools.panel == .ink ? nil : session.tools.panel },
            set: { if session.tools.panel != .ink { session.tools.panel = $0 } }
        )) { panel in ToolPanel(session: session, panel: panel) }
    }

    private func content(_ book: Book) -> some View {
        GeometryReader { proxy in
            let markY = session.activeCardID == nil && session.tools.mode == .select ? session.panelMarkY : nil
            let panel = CardPanelLayout(size: proxy.size, visible: session.showsSidebar && !session.viewingCitation, markY: markY)
            ZStack(alignment: panel.alignment) {
                PDFReader(book: book, session: session, host: readerHost, sidebarInsets: panel.insets)
                    .overlay {
                        if session.tools.mode == .write {
                            InkPalette(session: session).padding(.trailing, panel.insets.right)
                        }
                    }
                    .popover(item: Binding(get: { session.attachmentPreview }, set: { value in
                        if value == nil { session.cancelAttachment() }
                    }), attachmentAnchor: .rect(.rect(session.attachmentAnchor))) { copy in
                        AttachmentPane(session: session, copy: copy)
                    }
                    .padding(.trailing, panel.wide && session.showsSidebar ? panel.width : 0)
                if session.showsSidebar {
                    CardList(session: session, wide: panel.wide, openSettings: openSettings) { id in
                        prepareToLeaveReader()
                        path.append(.editCard(id))
                    }
                    .id(book.id)
                    .frame(width: panel.width, height: panel.height)
                    .background(Color(uiColor: .secondarySystemBackground))
                    .overlay(alignment: .leading) { Rectangle().fill(Color(uiColor: .separator)).frame(width: 0.5) }
                    .shadow(color: .black.opacity(panel.height == nil ? 0 : 0.10), radius: 10)
                    .opacity(session.viewingCitation ? 0 : 1)
                    .accessibilityHidden(session.viewingCitation)
                    .allowsHitTesting(!session.viewingCitation)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if session.viewingCitation {
                    Button("返回对话", systemImage: "bubble.left.and.text.bubble.right") {
                        session.viewingCitation = false
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .padding(24)
                    .accessibilityIdentifier("citation.return")
                }
            }
            .onChange(of: panel.wide) { if panel.wide { session.viewingCitation = false } }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}
