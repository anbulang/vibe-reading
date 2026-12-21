import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let session: ReaderSession
    @Environment(\.dismiss) private var dismiss

    private enum Shelf {
        case loading
        case failed
        case loaded(LibraryCatalog)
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
    @State private var importRequest: LibraryImportRequest?
    @State private var activity: String?
    @State private var failure: Failure?
    @State private var renaming: Target?
    @State private var draftTitle = ""
    @State private var deleting: Target?
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var scope = LibraryScope.all
    @State private var selection: LibrarySelection?
    @State private var deletionReview: LibraryDeletionReview?
    @State private var editingGroups: LibraryGroupRoute?
    @State private var visibleBook: String?
    @AppStorage private var layout: LibraryLayout
    @AppStorage private var sort: LibrarySort
    @ScaledMetric(relativeTo: .title2) private var menuIconSize: CGFloat = 24

    init(session: ReaderSession) {
        self.session = session
        _layout = AppStorage(wrappedValue: .grid, LibraryLayout.preferenceKey(for: session.library.root))
        _sort = AppStorage(wrappedValue: LibrarySort(), LibrarySort.preferenceKey(for: session.library.root))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(selection.map { "已选 \($0.ids.count) 本" } ?? "书库")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if selection != nil {
                            Button("取消") { selection = nil }
                                .accessibilityLabel("取消选择")
                                .accessibilityIdentifier("library.selection.cancel")
                        } else {
                            Button("关闭") { dismiss() }
                                .accessibilityIdentifier("library.close")
                        }
                    }
                }
                .navigationDestination(item: $importRequest) { request in
                    LibraryImportView(request: request, library: session.library, update: display, select: selectImported)
                }
        }
        .task(id: reload) { await load() }
        .disabled(activity != nil)
        .interactiveDismissDisabled(activity != nil || importRequest != nil || selection?.ids.isEmpty == false)
        .sheet(item: $editingGroups) { route in
            if case .loaded(let catalog) = shelf {
                LibraryGroupEditor(route: route, catalog: catalog, library: session.library, sort: sort) { updated in
                    display(updated)
                    if case .batch = route { selection = nil }
                }
            }
        }
        .sheet(item: $deletionReview) { review in
            LibraryBatchDeletionSheet(review: review, session: session) { books in
                selection = nil
                replaceBooks(books)
            }
        }
        .overlay {
            if let activity {
                ProgressView(activity)
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 18))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf],
                      allowsMultipleSelection: true, onCompletion: receiveFiles)
        .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { target in
            TextField("书名", text: $draftTitle)
                .autocorrectionDisabled()
                .accessibilityIdentifier("library.title")
            Button("取消", role: .cancel) { }
            Button("保存") { rename(target.book, to: draftTitle) }
                .disabled(target.book.newTitle(draftTitle) == nil)
        } message: { target in
            Text("只更改\(target.name)在本机的显示名称。")
        }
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

    @ViewBuilder private var content: some View {
        switch shelf {
        case .loading:
            ProgressView("正在读取书库…")
        case .failed:
            ContentUnavailableView {
                Label("书库暂时无法读取", systemImage: "exclamationmark.triangle")
            } description: {
                Text("请稍后重试，或直接导入 PDF。")
            } actions: {
                Button("重试") { reload += 1 }.buttonStyle(.borderedProminent)
                importButton
            }
        case .loaded(let catalog):
            loaded(catalog)
        }
    }

    private func loaded(_ catalog: LibraryCatalog) -> some View {
        let search = LibrarySearch(query)
        let books = catalog.visible(in: scope, matching: search, sort: sort)
        let summary = selection?.summary(in: books)
        return VStack(spacing: 0) {
            LibraryScopeBar(catalog: catalog, scope: $scope, layout: $layout, selecting: selection != nil) {
                editingGroups = .manage
            }
            Divider()
            if !catalog.books.isEmpty {
                LibrarySortBar(sort: $sort, searching: !search.isEmpty, count: books.count)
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
                    importButton
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selection, let summary {
                LibraryBatchBar(count: selection.ids.count, hiddenCount: summary.hiddenCount) {
                    editingGroups = .batch(selection.ids, hiddenCount: summary.hiddenCount)
                } review: {
                    deletionReview = selection.review(in: catalog, visible: books, sort: sort, currentID: session.book?.id)
                    if deletionReview == nil {
                        failure = Failure(title: "无法删除", message: LibraryEditError.stale.localizedDescription)
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索书名")
        // 从输入切到整理时只收起键盘，保留搜索词、分组和已勾选的书。
        .searchFocused($searchFocused)
        .onChange(of: scope) { searchFocused = false }
        .onChange(of: layout) { searchFocused = false }
        .searchPresentationToolbarBehavior(.avoidHidingContent)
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
                Text("导入 PDF 后，可以从上次读到的位置继续。")
            } actions: {
                importButton.buttonStyle(.borderedProminent).controlSize(.large)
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
                    Button("添加书籍") { editingGroups = .books(id) }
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

    private var importButton: some View {
        Button("导入 PDF", systemImage: "plus", action: chooseFiles)
            .labelStyle(.titleAndIcon)
            .accessibilityHint("可选择多份 PDF。重复的书会自动跳过")
            .accessibilityIdentifier("library.import")
    }

    private func chooseFiles() {
        guard !importing, importRequest == nil else { return }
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
            guard !files.isEmpty, importRequest == nil else { return }
            importRequest = LibraryImportRequest(files: files)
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
        query = ""
        scope = .all
        selection = picked
        visibleBook = first.id
    }

    private func actions(for target: Target) -> some View {
        Menu {
            Button(target.book.isPinned ? "取消置顶" : "置顶",
                   systemImage: target.book.isPinned ? "pin.slash" : "pin") { togglePin(target.book) }
            Button("设置分组", systemImage: "folder") { editingGroups = .membership(target.book.id) }
            Button("重命名", systemImage: "pencil") {
                draftTitle = target.book.title
                renaming = target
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
        shelf = .loading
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
        activity = "正在打开…"
        Task {
            do {
                try await session.open(choice, allowReadOnly: allowReadOnly)
                dismiss()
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

    private func rename(_ book: ShelfBook, to title: String) {
        edit(progress: "正在保存…", failureTitle: "未能重命名") {
            replaceBooks(try await session.renameBook(book, to: title))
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
                let message: String
                if let reason = error as? LibraryEditError {
                    message = reason.localizedDescription
                } else if let reason = error as? LibraryError, reason == .busy || reason == .unsaved {
                    message = reason.localizedDescription
                } else {
                    message = "书库未能更新，请检查本机可用空间和文件后再试。"
                }
                failure = Failure(title: failureTitle, message: message)
            }
        }
    }
}

private struct LibraryScopeBar: View {
    let catalog: LibraryCatalog
    @Binding var scope: LibraryScope
    @Binding var layout: LibraryLayout
    let selecting: Bool
    let manage: () -> Void

    private var title: String {
        switch scope {
        case .all: "全部"
        case .ungrouped: "未分组"
        case .group(let id): catalog.groups.first(where: { $0.id == id })?.name ?? "全部"
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                scopeMenu.frame(minWidth: 90, alignment: .leading)
                Spacer(minLength: 0)
                if !selecting { manageButton.fixedSize() }
                picker.frame(width: 104)
            }
            VStack(spacing: 4) {
                HStack {
                    scopeMenu
                    Spacer(minLength: 0)
                    if !selecting { manageButton }
                }
                picker
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }

    private var manageButton: some View {
        Button("管理分组", action: manage)
            .frame(minHeight: 44)
            .layoutPriority(1)
            .accessibilityIdentifier("library.manageGroups")
    }

    private var picker: some View {
        Picker("书库视图", selection: $layout) {
            Image(systemName: "square.grid.2x2")
                .accessibilityLabel("网格")
                .tag(LibraryLayout.grid)
            Image(systemName: "list.bullet")
                .accessibilityLabel("列表")
                .tag(LibraryLayout.list)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .accessibilityIdentifier("library.layout")
    }

    private var scopeMenu: some View {
        Menu {
            option("全部", count: catalog.books.count, scope: .all, id: "all")
            option("未分组", count: catalog.ungroupedCount, scope: .ungrouped, id: "ungrouped")
            if !catalog.groups.isEmpty {
                Divider()
                ForEach(catalog.groups) { group in
                    option(group.name, count: group.bookIDs.count, scope: .group(group.id), id: group.id.uuidString)
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: scope == .all ? "books.vertical" : "folder")
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.headline)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("查看分组，\(title)")
        .accessibilityIdentifier("library.scope")
    }

    private func option(_ name: String, count: Int, scope value: LibraryScope, id: String) -> some View {
        Button { scope = value } label: {
            if scope == value {
                Label("\(name) · \(count) 本", systemImage: "checkmark")
            } else {
                Text("\(name) · \(count) 本")
            }
        }
        .accessibilityIdentifier("library.scope.\(id)")
    }
}
