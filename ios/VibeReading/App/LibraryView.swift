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
        let message: String
        var readOnlyChoice: BookChoice?
    }

    @State private var shelf = Shelf.loading
    @State private var reload = 0
    @State private var importing = false
    @State private var opening = false
    @State private var failure: Failure?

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
        .disabled(opening)
        .interactiveDismissDisabled(opening)
        .overlay {
            if opening {
                ProgressView("正在打开…")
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
        .alert(failure?.readOnlyChoice == nil ? "无法打开" : "阅读记录无法恢复",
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
                        LibraryBookButton(book: book, code: codes[book.id], session: session) {
                            open(.shelf(book.id))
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
        guard !opening else { return }
        opening = true
        Task {
            do {
                try await session.open(choice, allowReadOnly: allowReadOnly)
                dismiss()
            } catch {
                opening = false
                guard !(error is CancellationError) else { return }
                var issue = Failure(message: LibraryError.openingMessage(error))
                if case LibraryError.damagedRecord = error { issue.readOnlyChoice = choice }
                failure = issue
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
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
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
