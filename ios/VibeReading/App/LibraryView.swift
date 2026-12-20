import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let session: ReaderSession
    @Environment(\.dismiss) private var dismiss

    private enum Shelf {
        case loading
        case failed
        case loaded([ShelfBook])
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
    @State private var activity: String?
    @State private var failure: Failure?
    @State private var renaming: Target?
    @State private var draftTitle = ""
    @State private var deleting: Target?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("书库")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                            .accessibilityIdentifier("library.close")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        if case .loaded(let books) = shelf, !books.isEmpty {
                            importButton
                        }
                    }
                }
        }
        .task(id: reload) { await load() }
        .disabled(activity != nil)
        .interactiveDismissDisabled(activity != nil)
        .overlay {
            if let activity {
                ProgressView(activity)
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 18))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url): open(.file(url))
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    failure = Failure(message: LibraryError.openingMessage(error))
                }
            }
        }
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
            Text("\(current)将删除本机 PDF 副本、阅读进度、手动分章、卡片、对话、草稿和手写。原始 PDF 不受影响。\n此操作无法撤销。")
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
        case .loaded(let books) where books.isEmpty:
            ContentUnavailableView {
                Label("书库还没有书", systemImage: "books.vertical")
            } description: {
                Text("导入 PDF 后，可以从上次读到的位置继续。")
            } actions: {
                importButton.buttonStyle(.borderedProminent).controlSize(.large)
            }
        case .loaded(let books):
            let codes = ShelfBook.distinguishingCodes(for: books)
            List {
                Section {
                    ForEach(books) { book in
                        HStack(spacing: 10) {
                            LibraryBookButton(book: book, code: codes[book.id], session: session) {
                                open(.shelf(book.id))
                            }
                            actions(for: Target(book: book, code: codes[book.id]))
                        }
                    }
                } header: {
                    HStack {
                        Text("最近阅读")
                        Spacer()
                        Text("\(books.count) 本")
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var importButton: some View {
        Button("导入 PDF", systemImage: "plus") { importing = true }
            .labelStyle(.titleAndIcon)
            .accessibilityIdentifier("library.import")
    }

    private func actions(for target: Target) -> some View {
        Menu {
            Button("重命名", systemImage: "pencil") {
                draftTitle = target.book.title
                renaming = target
            }
            Button("删除", systemImage: "trash", role: .destructive) { deleting = target }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("管理\(target.name)")
        .accessibilityIdentifier("library.actions.\(target.book.id)")
    }

    private func load() async {
        shelf = .loading
        do {
            let books = try await session.library.shelf()
            try Task.checkCancellation()
            shelf = .loaded(books)
        } catch is CancellationError {
            return
        } catch {
            shelf = .failed
        }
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
            shelf = .loaded(try await session.renameBook(book, to: title))
        }
    }

    private func delete(_ book: ShelfBook) {
        edit(progress: "正在删除…", failureTitle: "未能删除") {
            let result = try await session.deleteBook(book)
            shelf = .loaded(result.books)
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

private struct LibraryBookButton: View {
    let book: ShelfBook
    let code: String?
    let session: ReaderSession
    let action: () -> Void
    @State private var saved: ShelfProgress?

    var body: some View {
        let current = session.book?.id == book.id
        let progress = current ? .page(session.page + 1) : saved
        let label = progress.map(book.pageLabel) ?? "正在读取进度…"
        return Button(action: action) {
            LibraryBookRow(title: book.title, pageLabel: label, current: current,
                           unavailable: progress == .unavailable, code: code)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([book.title, code, current ? "正在读" : nil, label].compactMap { $0 }.joined(separator: "，"))
        .accessibilityHint(current ? "返回当前书籍" : "从上次的位置继续阅读")
        .accessibilityIdentifier("library.book.\(book.id)")
        .task(id: book.id) {
            guard !current else { return }
            let result = await session.library.progress(for: book)
            if !Task.isCancelled { saved = result }
        }
    }
}

private struct LibraryBookRow: View {
    let title: String
    let pageLabel: String
    let current: Bool
    let unavailable: Bool
    var code: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: unavailable ? "exclamationmark.triangle" : current ? "book.fill" : "book.closed")
                .font(.title2)
                .foregroundStyle(unavailable ? Color.orange : current ? .accentColor : .secondary)
                .frame(width: 46, height: 56)
                .background(current ? Color.accentColor.opacity(0.09) : Color.secondary.opacity(0.08),
                            in: .rect(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline).lineLimit(3).multilineTextAlignment(.leading)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { metadata }
                    VStack(alignment: .leading, spacing: 5) { metadata }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var metadata: some View {
        if current {
            Text("正在读").font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 5))
        }
        Text(pageLabel).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        if let code {
            Text(code).font(.caption.monospaced()).foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.quaternary, in: .rect(cornerRadius: 5))
        }
    }
}

#if DEBUG
#Preview("最近阅读") {
    List {
        LibraryBookRow(title: "滑动窗口", pageLabel: "第 25 页 / 共 80 页", current: true, unavailable: false)
        LibraryBookRow(title: "第二本样书", pageLabel: "第 3 页 / 共 4 页", current: false, unavailable: false)
        LibraryBookRow(title: "同名的长标题不会遮住书籍标识", pageLabel: "第 3 页 / 共 4 页",
                       current: false, unavailable: false, code: "A7E364")
        LibraryBookRow(title: "本机书籍", pageLabel: "副本不可用", current: false, unavailable: true)
    }
}
#endif
