import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let session: ReaderSession
    let showReader: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    private enum Shelf {
        case loading
        case failed
        case loaded(LibraryCatalog)
    }

    private enum Destination: Hashable {
        case rename(String)
        case groups(LibraryGroupRoute)
        case review(LibraryDeletionReview)
        case importing(LibraryImportRequest, previousQuery: String)
    }

    private struct Failure {
        var title = "无法打开"
        let message: String
        var readOnlyChoice: BookChoice?
    }

    private struct Target {
        let book: ShelfBook
        let code: String?

        var name: String { "《\(book.title)》" + (code.map { " · \($0)" } ?? "") }
    }

    @State private var shelf = Shelf.loading
    @State private var reload = 0
    @State private var importing = false
    @State private var openDirectly = false
    @State private var showingCloudSettings = false
    @State private var destination: Destination?
    @State private var activity: String?
    @State private var failure: Failure?
    @State private var deleting: Target?
    @State private var query = ""
    @State private var searchPresented = false
    @FocusState private var searchFocused: Bool
    @State private var scope = LibraryScope.all
    @State private var selection: LibrarySelection?
    @State private var visibleBook: String?
    @AppStorage private var layout: LibraryLayout
    @AppStorage private var sort: LibrarySort
    @ScaledMetric(relativeTo: .title2) private var menuIconSize: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var actionIconWidth: CGFloat = 26

    init(session: ReaderSession, showReader: @escaping () -> Void) {
        self.session = session
        self.showReader = showReader
        _layout = AppStorage(wrappedValue: .grid, LibraryLayout.preferenceKey(for: session.library.root))
        _sort = AppStorage(wrappedValue: LibrarySort(), LibrarySort.preferenceKey(for: session.library.root))
    }

    var body: some View {
        VStack(spacing: 0) {
            if session.saveFailed { ReadingSaveRetry(session: session) }
            content
        }
        .navigationTitle(selection.map { "已选 \($0.ids.count) 本" } ?? "书库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if selection != nil {
                    Button("取消") { selection = nil }
                        .accessibilityLabel("取消选择")
                        .accessibilityIdentifier("library.selection.cancel")
                } else if let book = session.book {
                    actionButton("继续阅读", icon: "book", compact: compactToolbar) { open(.shelf(book.id)) }
                        .accessibilityValue("\(book.title)，第 \(session.page + 1) 页")
                        .accessibilityIdentifier("library.resume")
                }
            }
            if selection == nil {
                ToolbarItem(placement: .topBarLeading) {
                    actionButton("云端文字辅助", icon: "cloud", compact: compactToolbar) {
                        searchFocused = false
                        showingCloudSettings = true
                    }
                    .accessibilityIdentifier("library.cloudSettings")
                }
            }
        }
        .navigationDestination(item: $destination) { page in
            destinationView(page)
        }
        .sheet(isPresented: $showingCloudSettings) {
            CloudSettingsView(settings: session.cloudSettings)
        }
        .task(id: reload) { await load() }
        .disabled(activity != nil)
        .overlay {
            if let activity {
                ProgressView(activity)
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 18))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf],
                      allowsMultipleSelection: !openDirectly, onCompletion: receiveFiles)
        .alert("删除\(deleting?.name ?? "书籍")？",
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { target in
            Button("取消", role: .cancel) { }
            Button("删除", role: .destructive) { delete(target.book) }
        } message: { target in
            let current = session.book?.id == target.book.id ? "这是正在读的书。\n" : ""
            Text(current + LibraryDeletionReview.warning)
        }
        .alert(failure?.title ?? "无法打开",
               isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
               presenting: failure) { issue in
            if let choice = issue.readOnlyChoice {
                Button("取消", role: .cancel) { }
                Button("只读打开") { open(choice, allowReadOnly: true) }
            } else {
                Button("知道了", role: .cancel) { }
            }
        } message: { issue in Text(issue.message) }
    }

    @ViewBuilder private func destinationView(_ page: Destination) -> some View {
        switch page {
        case .importing(let request, let previousQuery):
            LibraryImportView(request: request, library: session.library, update: display,
                              select: selectImported, done: { query = previousQuery })
        case .rename(let id):
            if case .loaded(let catalog) = shelf, let book = catalog.books.first(where: { $0.id == id }) {
                LibraryRenameView(book: book, code: catalog.codes[id], session: session, didSave: replaceBooks)
            }
        case .groups(let route):
            if case .loaded(let catalog) = shelf {
                LibraryGroupEditor(route: route, catalog: catalog, library: session.library, sort: sort) { updated in
                    display(updated)
                    if case .batch = route { selection = nil }
                }
            }
        case .review(let review):
            LibraryBatchDeletionView(review: review, session: session) { books in
                selection = nil
                replaceBooks(books)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch shelf {
        case .loading:
            ProgressView("正在读取书库…")
        case .failed:
            ContentUnavailableView {
                Label("书库暂时无法读取", systemImage: "exclamationmark.triangle")
            } description: {
                Text("请稍后重试，或直接打开 PDF。")
            } actions: {
                Button("重试") { reload += 1 }.buttonStyle(.borderedProminent)
                openButton()
                importButton()
            }
        case .loaded(let catalog):
            loaded(catalog)
        }
    }

    private func loaded(_ catalog: LibraryCatalog) -> some View {
        let search = LibrarySearch(query)
        let books = catalog.visible(in: scope, matching: search, sort: sort)
        let summary = selection?.summary(in: books)
        return GeometryReader { proxy in
            let width = LibraryLayout.sidebarWidth(available: proxy.size.width, accessibility: typeSize.isAccessibilitySize)
            HStack(spacing: 0) {
                if width > 0 {
                    scopes(catalog, compact: false).frame(width: width)
                    Divider()
                }
                VStack(spacing: 0) {
                    if width == 0 {
                        HStack(spacing: 12) {
                            scopes(catalog, compact: true)
                            if !typeSize.isAccessibilitySize {
                                LibraryLayoutPicker(layout: $layout).frame(width: 104)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 4)
                        Divider()
                    }
                    if !catalog.books.isEmpty {
                        HStack(spacing: 16) {
                            LibrarySortBar(sort: $sort, searching: !search.isEmpty, count: books.count)
                            if width > 0 || typeSize.isAccessibilitySize {
                                LibraryLayoutPicker(layout: $layout).frame(width: 104)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: .systemGroupedBackground))
                        .onChange(of: sort) {
                            searchFocused = false
                            visibleBook = books.first?.id
                        }
                    }
                    if books.isEmpty {
                        emptyResults(catalog, searching: !search.isEmpty)
                    } else {
                        LibraryResults(books: books, catalog: catalog, layout: layout, visibleBook: $visibleBook,
                                       session: session, selection: selection, activate: activate) { book in
                            actions(for: Target(book: book, code: catalog.codes[book.id]))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let summary {
                    Button(summary.allSelected ? "取消全选" : "全选") { selection?.toggleAll(in: books) }
                        .disabled(books.isEmpty)
                        .accessibilityLabel(summary.allSelected ? "取消全选当前结果" : "全选当前结果")
                        .accessibilityIdentifier("library.selectAll")
                } else if !catalog.books.isEmpty {
                    Button("选择") { selection = LibrarySelection() }
                        .accessibilityIdentifier("library.select")
                    openButton(compact: compactToolbar)
                    importButton(compact: compactToolbar)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selection, let summary {
                LibraryBatchBar(count: selection.ids.count, hiddenCount: summary.hiddenCount) {
                    destination = .groups(.batch(selection.ids, hiddenCount: summary.hiddenCount))
                } review: {
                    if let review = selection.review(in: catalog, visible: books, sort: sort, currentID: session.book?.id) {
                        destination = .review(review)
                    } else {
                        failure = Failure(title: "无法删除", message: LibraryEditError.stale.localizedDescription)
                    }
                }
            }
        }
        .searchable(text: $query, isPresented: $searchPresented,
                    placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索书名")
        // 普通切换只收起键盘，保留搜索词、分组和已勾选的书。
        .searchFocused($searchFocused)
        .onChange(of: destination) { if destination != nil { searchFocused = false } }
        .onChange(of: scope) { searchFocused = false }
        .onChange(of: layout) { searchFocused = false }
        .searchPresentationToolbarBehavior(.avoidHidingContent)
    }

    private func scopes(_ catalog: LibraryCatalog, compact: Bool) -> some View {
        LibrarySidebar(catalog: catalog, scope: $scope, compact: compact, selecting: selection != nil) {
            destination = .groups(.manage)
        }
    }

    private func activate(_ book: ShelfBook) {
        if selection != nil { selection?.toggle(book.id) }
        else { open(.shelf(book.id)) }
    }

    @ViewBuilder private func emptyResults(_ catalog: LibraryCatalog, searching: Bool) -> some View {
        if catalog.books.isEmpty {
            ContentUnavailableView {
                Label("书库还没有书", systemImage: "books.vertical")
            } description: {
                Text("打开一本 PDF 开始阅读，或一次导入多本书。")
            } actions: {
                ViewThatFits(in: .horizontal) {
                    if !typeSize.isAccessibilitySize {
                        HStack(spacing: 12) { emptyActions }
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(spacing: 12) { emptyActions }
                }
                .controlSize(.large)
            }
        } else if searching {
            ContentUnavailableView {
                Label("没有匹配的书", systemImage: "magnifyingglass")
            } description: {
                Text("换个书名关键词试试。")
            } actions: {
                if scope != .all {
                    Button("在全部书籍中搜索") { scope = .all }
                        .accessibilityIdentifier("library.searchAll")
                }
                Button("清除搜索") { query = "" }
                    .accessibilityIdentifier("library.clearSearch")
            }
        } else if case .group(let id) = scope {
            ContentUnavailableView {
                Label("这个分组还没有书", systemImage: "folder")
            } actions: {
                if selection != nil {
                    Button("查看全部") { scope = .all }
                } else {
                    Button("添加书籍") { destination = .groups(.books(id)) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("library.addBooks")
                }
            }
        } else {
            ContentUnavailableView {
                Label("所有书都已分组", systemImage: "checkmark.circle")
            } actions: {
                Button("查看全部") { scope = .all }
            }
        }
    }

    @ViewBuilder private var emptyActions: some View {
        openButton().buttonStyle(.borderedProminent)
        importButton().buttonStyle(.bordered)
    }

    private var compactToolbar: Bool { sizeClass == .compact || typeSize.isAccessibilitySize }

    // 原生工具栏会将带 systemImage 的按钮折叠为图标。宽屏直接显示动词，便于区分打开和批量导入。
    private func actionButton(_ title: String, icon: String, compact: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .frame(minWidth: compact ? nil : actionIconWidth)
                if !compact { Text(title) }
            }
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        }
        .accessibilityLabel(title)
    }

    private func openButton(compact: Bool = false) -> some View {
        actionButton("打开 PDF", icon: "folder", compact: compact) {
            guard !importing, destination == nil else { return }
            searchFocused = false
            openDirectly = true
            importing = true
        }
        .accessibilityHint("打开一本 PDF 开始阅读，也可以重新选择原件修复副本")
        .accessibilityIdentifier("book.open")
    }

    private func importButton(compact: Bool = false) -> some View {
        actionButton("导入 PDF", icon: "plus", compact: compact, action: chooseFiles)
            .accessibilityHint("可选择多份 PDF。重复的书会自动跳过")
            .accessibilityIdentifier("library.import")
    }

    private func chooseFiles() {
        guard !importing, destination == nil else { return }
        searchFocused = false
        openDirectly = false
        #if DEBUG
        do {
            if let files = try DebugFixture.importFiles(for: session.library.root) {
                receiveFiles(.success(files))
                return
            }
        } catch {
            receiveFiles(.failure(error))
            return
        }
        #endif
        importing = true
    }

    private func receiveFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let files):
            guard let first = files.first, destination == nil else { return }
            if openDirectly {
                open(.file(first))
            } else {
                // 搜索框失焦后，系统可能只清掉可见文字。同步清空绑定，让「完成」能恢复文字和书目。
                let previousQuery = query
                searchPresented = false
                query = ""
                destination = .importing(LibraryImportRequest(files: files), previousQuery: previousQuery)
            }
        case .failure(let error):
            guard !(error is CancellationError), (error as? CocoaError)?.code != .userCancelled else { return }
            failure = Failure(title: "未能选择文件", message: "请检查文件是否可用，再选择要导入的 PDF。")
        }
    }

    private func selectImported(_ ids: Set<String>) {
        guard case .loaded(let catalog) = shelf else { return }
        let added = sort.ordered(catalog.books.filter { ids.contains($0.id) })
        guard let first = added.first else { return }
        var picked = LibrarySelection()
        picked.toggleAll(in: added)
        scope = .all
        selection = picked
        visibleBook = first.id
    }

    private func actions(for target: Target) -> some View {
        Menu {
            Button(target.book.isPinned ? "取消置顶" : "置顶",
                   systemImage: target.book.isPinned ? "pin.slash" : "pin") { togglePin(target.book) }
            Button("设置分组", systemImage: "folder") { destination = .groups(.membership(target.book.id)) }
            Button("重命名", systemImage: "pencil") {
                destination = .rename(target.book.id)
            }
            Button("删除", systemImage: "trash", role: .destructive) { deleting = target }
        } label: {
            let size = LibraryLayout.menuSymbol(scaled: menuIconSize)
            Image(systemName: "ellipsis.circle")
                .resizable().scaledToFit()
                .frame(width: size, height: size)
                .frame(width: LibraryLayout.menuTarget, height: LibraryLayout.menuTarget)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .buttonStyle(.borderless)
        .accessibilityLabel("管理\(target.name)")
        .accessibilityIdentifier("library.actions.\(target.book.id)")
    }

    private func load() async {
        // 从子页返回时保留现有列表，刷新刚读过的书与阅读顺序。
        if case .failed = shelf { shelf = .loading }
        do {
            let catalog = try await session.library.catalog()
            try Task.checkCancellation()
            display(catalog)
        } catch is CancellationError {
            return
        } catch {
            shelf = .failed
        }
    }

    private func display(_ catalog: LibraryCatalog) {
        scope = catalog.resolved(scope)
        if catalog.books.isEmpty { query = "" }
        shelf = .loaded(catalog)
    }

    private func replaceBooks(_ books: [ShelfBook]) {
        guard case .loaded(let catalog) = shelf else { return }
        display(LibraryCatalog(books: books, groups: catalog.groups))
    }

    private func open(_ choice: BookChoice, allowReadOnly: Bool = false) {
        guard activity == nil else { return }
        searchFocused = false
        activity = "正在打开…"
        Task {
            do {
                try await session.open(choice, allowReadOnly: allowReadOnly)
                activity = nil
                showReader()
            } catch {
                activity = nil
                guard !(error is CancellationError) else { return }
                var issue = Failure(message: LibraryError.openingMessage(error))
                if case LibraryError.damagedRecord = error {
                    issue.title = "阅读记录无法恢复"
                    issue.readOnlyChoice = choice
                }
                failure = issue
            }
        }
    }

    private func togglePin(_ book: ShelfBook) {
        let pin = !book.isPinned
        edit(progress: pin ? "正在置顶…" : "正在取消置顶…", failureTitle: pin ? "未能置顶" : "未能取消置顶") {
            replaceBooks(try await session.library.setPinned(pin, for: book))
            visibleBook = book.id
        }
    }

    private func delete(_ book: ShelfBook) {
        edit(progress: "正在删除…", failureTitle: "未能删除") {
            let result = try await session.deleteBook(book)
            replaceBooks(result.books)
            if result.cleanupPending {
                failure = Failure(title: "清理尚未完成", message: LibraryEditError.cleanupPending.localizedDescription)
            }
        }
    }

    private func edit(progress: String, failureTitle: String, operation: @escaping @MainActor () async throws -> Void) {
        guard activity == nil else { return }
        activity = progress
        Task {
            defer { activity = nil }
            do { try await operation() }
            catch is CancellationError { }
            catch {
                failure = Failure(title: failureTitle, message: LibraryEditError.message(for: error))
            }
        }
    }
}

extension LibraryEditError {
    static func message(for error: Error) -> String {
        if let reason = error as? LibraryEditError { return reason.localizedDescription }
        if let reason = error as? LibraryError, reason == .busy || reason == .unsaved {
            return reason.localizedDescription
        }
        return "书库未能更新，请检查本机可用空间和文件后再试。"
    }
}
