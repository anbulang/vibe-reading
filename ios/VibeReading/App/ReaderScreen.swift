import SwiftUI
import UniformTypeIdentifiers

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

struct ReaderScreen: View {
    @Environment(\.scenePhase) private var phase
    #if DEBUG
    @State private var session = ReaderSession(root: DebugFixture.current?.root ?? BookLibrary.defaultRoot)
    #else
    @State private var session = ReaderSession()
    #endif
    private enum Sheet: Identifiable {
        case library
        case chapters(Book)

        var id: String {
            switch self {
            case .library: "library"
            case .chapters(let book): book.id
            }
        }
    }
    @State private var choosingBook = false
    @State private var sheet: Sheet?

    var body: some View {
        // 删当前书时阅读页切换到欢迎页，保持同一个书库呈现节点和启动任务。
        ZStack {
            if let book = session.book {
                VStack(spacing: 0) {
                    header(book)
                    if session.saveFailed {
                        Button("未保存，重试", systemImage: "exclamationmark.arrow.triangle.2.circlepath") {
                            Task { await session.retry() }
                        }.foregroundStyle(.orange).padding(6)
                    } else if session.readOnly {
                        Text("阅读记录无法恢复 · 只读").font(.footnote).padding(6)
                    }
                    Divider()
                    content(book)
                }
            } else if !session.busy {
                welcome
            } else {
                Color(uiColor: .systemBackground)
            }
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
                }
            }
            .padding(.top, 64)
        }
        .disabled(session.busy)
        .onChange(of: phase) { _, value in
            if value != .active { session.saveBeforeSuspension() }
        }
        .onChange(of: session.tools.current) { session.syncPreferences() }
        .onChange(of: session.tools.color) { session.syncPreferences() }
        .onChange(of: session.showsSidebar) { _, open in
            if !open && session.activeCardID != nil { session.closeConversation() }
            session.syncPreferences()
        }
        .task {
            #if DEBUG
            if let fixture = DebugFixture.current { await fixture.prepare(session); return }
            #endif
            await session.restore()
        }
        .fileImporter(isPresented: $choosingBook, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url): Task { await session.load(url) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { session.message = "文件暂时无法读取，请再试一次。" }
            }
        }
        .alert("阅读记录无法恢复", isPresented: Binding(
            get: { session.pendingReadOnlyImport != nil },
            set: { if !$0 { session.pendingReadOnlyImport = nil } }
        ), presenting: session.pendingReadOnlyImport) { url in
            Button("取消", role: .cancel) { }
            Button("只读打开") { Task { await session.load(url, allowReadOnly: true) } }
        } message: { _ in Text(LibraryError.damagedRecord.localizedDescription) }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .library: LibraryView(session: session)
            case .chapters(let book): ChapterManager(session: session, book: book)
            }
        }
        .alert("阅读提示", isPresented: Binding(get: { sheet == nil && session.message != nil },
                                            set: { if !$0 { session.message = nil } })) {
            Button("知道了", role: .cancel) { session.message = nil }
        } message: { Text(session.message ?? "") }
    }

    private var welcome: some View {
        VStack(spacing: 20) {
            Image(systemName: "book.pages")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.tint)
            Text("Vibe Reading").font(.largeTitle.weight(.semibold))
            Text("打开一本书，随手写下你的想法。").foregroundStyle(.secondary)
            Button { choosingBook = true } label: {
                Label("打开 PDF", systemImage: "folder").padding(.horizontal, 22)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 12)
            .accessibilityIdentifier("book.open")
            libraryButton
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private var libraryButton: some View {
        Button("书库", systemImage: "books.vertical") {
            session.controller?.selection.cancel()
            sheet = .library
        }
        .accessibilityIdentifier("library.open")
    }

    private func header(_ book: Book) -> some View {
        ViewThatFits(in: .horizontal) {
            bar(book, compact: false)
            bar(book, compact: true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
        .background(Color(uiColor: .systemBackground))
    }

    private func bar(_ book: Book, compact: Bool) -> some View {
        HStack(spacing: 14) {
            Menu {
                libraryButton
                Button("打开其他 PDF", systemImage: "folder") { choosingBook = true }
                Button("管理章节", systemImage: "list.bullet.rectangle") {
                    session.controller?.selection.cancel()
                    sheet = .chapters(book)
                }
                .accessibilityIdentifier("chapters.manage")
                .disabled(!session.canManageChapters)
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
                        Text("Vibe Reading").font(.headline)
                        Divider().frame(height: 22).padding(.horizontal, 6)
                    }
                    Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(.secondary)
                    if !compact {
                        Text(session.chapter?.title ?? book.title).lineLimit(1).frame(maxWidth: 320, alignment: .leading)
                    }
                }
                .foregroundStyle(Color(uiColor: .label)).frame(minHeight: 44)
            }
            .disabled(!session.canNavigate)
            .accessibilityLabel("目录与文件")
            .accessibilityIdentifier("book.chapters")
            Spacer(minLength: 4)
            if session.canReportSaved {
                Text("已保存").font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("reader.saved")
            }
            modePicker(compact: compact)
            if !compact {
                Text("\(session.page + 1) / \(book.pageCount)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Button {
                session.controller?.selection.cancel()
                session.showsSidebar.toggle()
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
        .popover(item: $session.tools.panel) { panel in ToolPanel(session: session, panel: panel) }
    }

    private func content(_ book: Book) -> some View {
        GeometryReader { proxy in
            let markY = session.activeCardID == nil && session.tools.mode == .select ? session.panelMarkY : nil
            let panel = CardPanelLayout(size: proxy.size, visible: session.showsSidebar, markY: markY)
            ZStack(alignment: panel.alignment) {
                PDFReader(book: book, session: session, sidebarInsets: panel.insets)
                    .overlay { if session.tools.mode == .write { InkPalette(session: session) } }
                    .popover(item: Binding(get: { session.attachmentPreview }, set: { value in
                        if value == nil { session.cancelAttachment() }
                    }), attachmentAnchor: .rect(.rect(session.attachmentAnchor))) { copy in
                        AttachmentPane(session: session, copy: copy)
                    }
                    .padding(.trailing, panel.wide && session.showsSidebar ? panel.width : 0)
                if session.showsSidebar {
                    CardList(session: session, wide: panel.wide)
                        .id(book.id)
                        .frame(width: panel.width, height: panel.height)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .overlay(alignment: .leading) { Rectangle().fill(Color(uiColor: .separator)).frame(width: 0.5) }
                        .shadow(color: .black.opacity(panel.height == nil ? 0 : 0.10), radius: 10)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}
