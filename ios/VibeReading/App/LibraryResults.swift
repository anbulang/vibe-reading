import SwiftUI

private extension LibrarySort.Field {
    var title: String {
        switch self {
        case .recent: "最近阅读时间"
        case .title: "书名"
        case .imported: "导入时间"
        }
    }

    func direction(reversed: Bool) -> String {
        if self == .title { return reversed ? "降序" : "升序" }
        return reversed ? "由旧到新" : "由新到旧"
    }
}

/// 即使在长书单中也能直接换排序，先选字段，再按需调整方向。
struct LibrarySortBar: View {
    @Binding var sort: LibrarySort
    let searching: Bool
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(LibrarySort.Field.allCases, id: \.self) { field in
                    let selected = sort.field == field
                    option(field.title, id: field.rawValue, selected: selected) {
                        if !selected { sort = LibrarySort(field) }
                    }
                }
                Divider()
                option(sort.field.direction(reversed: false), id: "forward", selected: !sort.reversed) {
                    sort.reversed = false
                }
                option(sort.field.direction(reversed: true), id: "reverse", selected: sort.reversed) {
                    sort.reversed = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                    ViewThatFits(in: .horizontal) {
                        Text("\(sort.field.title) · \(direction)").fixedSize(horizontal: true, vertical: false)
                        Text(sort.field.title).fixedSize(horizontal: true, vertical: false)
                        Text("排序")
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .accessibilityLabel("排序，\(sort.field.title)，\(direction)")
            .accessibilityIdentifier("library.sort")
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                if searching { Text("搜索结果 · \(count) 本").fixedSize(horizontal: true, vertical: false) }
                Text("\(count) 本")
            }
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .font(.subheadline.weight(.medium))
    }

    private var direction: String { sort.field.direction(reversed: sort.reversed) }

    private func option(_ title: String, id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("library.sort.\(id)")
    }
}

/// 两种布局共用书目、可见位置和异步任务。以书籍身份保持切换前的浏览位置。
struct LibraryResults<Actions: View>: View {
    let books: [ShelfBook]
    let catalog: LibraryCatalog
    let layout: LibraryLayout
    @Binding var visibleBook: String?
    let session: ReaderSession
    let selection: LibrarySelection?
    let activate: (ShelfBook) -> Void
    @ViewBuilder let actions: (ShelfBook) -> Actions
    @ScaledMetric(relativeTo: .body) private var minimumWidth: CGFloat = 148

    var body: some View {
        GeometryReader { proxy in
            let margin = layout.sideMargin(available: proxy.size.width)
            let count = layout.columnCount(width: proxy.size.width - 2 * margin, minimum: minimumWidth)
            let column = GridItem(.flexible(minimum: 0), spacing: LibraryLayout.spacing, alignment: .topLeading)
            ScrollView {
                LazyVGrid(columns: Array(repeating: column, count: count), spacing: layout == .grid ? 24 : 8) {
                    ForEach(books) { book in
                        let selected = selection?.ids.contains(book.id)
                        LibraryBookButton(book: book, code: catalog.codes[book.id],
                                          groups: catalog.groups(for: book.id).map(\.name),
                                          layout: layout, session: session, selected: selected,
                                          activate: { activate(book) })
                            .overlay(alignment: layout == .grid ? .bottomTrailing : .trailing) {
                                if let selected {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.title2)
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                        .frame(width: LibraryLayout.menuTarget, height: LibraryLayout.menuTarget)
                                        .accessibilityHidden(true)
                                        .allowsHitTesting(false)
                                } else {
                                    actions(book)
                                }
                            }
                            .padding(.horizontal, layout == .grid ? 0 : LibraryLayout.listRowInset)
                            .padding(.vertical, layout == .grid ? 0 : 10)
                            .background {
                                if layout == .list {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                                }
                                if selected == true {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color.accentColor.opacity(0.09))
                                }
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, margin)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .scrollPosition(id: $visibleBook, anchor: .top)
            .scrollDismissesKeyboard(.interactively)
        }
    }
}

private struct LibraryBookButton: View {
    let book: ShelfBook
    let code: String?
    let groups: [String]
    let layout: LibraryLayout
    let session: ReaderSession
    let selected: Bool?
    let activate: () -> Void
    @State private var saved: ShelfProgress?
    @State private var cover = LibraryCover.retry

    var body: some View {
        let current = session.book?.id == book.id
        let progress = cover.progress(saved: saved, currentPage: current ? session.page + 1 : nil)
        let label = progress.map(book.pageLabel) ?? "正在读取进度…"
        return Button(action: activate) {
            LibraryBookLabel(book: book, layout: layout, image: cover.image, pageLabel: label,
                             current: current, unavailable: progress == .unavailable, code: code, groups: groups)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(([book.title, code, book.isPinned ? "已置顶" : nil,
                              current ? "正在读" : nil, label].compactMap { $0 } + groups)
            .joined(separator: "，"))
        .accessibilityAddTraits(selected == true ? .isSelected : [])
        .accessibilityHint(selected.map { $0 ? "取消选择这本书" : "选择这本书" } ??
                           (current ? "返回当前书籍" :
                            progress == .unavailable ? LibraryError.repairHint : "从上次的位置继续阅读"))
        .accessibilityIdentifier("library.book.\(book.id)")
        .task(id: book.id) {
            guard !current else { return }
            let result = await session.library.progress(for: book)
            if !Task.isCancelled { saved = result }
        }
        .task(id: book.id, priority: .utility) {
            let result = await session.library.cover(for: book)
            if !Task.isCancelled { cover = result }
        }
        .onDisappear { cover = .retry }
    }
}

private struct LibraryBookLabel: View {
    let book: ShelfBook
    let layout: LibraryLayout
    let image: CGImage?
    let pageLabel: String
    let current: Bool
    let unavailable: Bool
    var code: String?
    var groups: [String] = []

    var body: some View {
        Group {
            if layout == .grid { tile } else { row }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 5) {
            LibraryBookCover(book: book, image: image, compact: false)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
            title.font(.subheadline.weight(.semibold))
            identifier
            groupNames
            VStack(alignment: .leading, spacing: 3) {
                readingBadge
                page
            }
            .frame(minHeight: LibraryLayout.menuTarget, alignment: .leading)
            .padding(.trailing, LibraryLayout.menuTarget)
        }
    }

    private var row: some View {
        HStack(spacing: 14) {
            LibraryBookCover(book: book, image: image, compact: true)
                .frame(width: 60, height: 80)
            VStack(alignment: .leading, spacing: 6) {
                title.font(.headline)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { readingBadge; page; identifier }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 5) { readingBadge; page; identifier }
                }
                groupNames
            }
        }
        .padding(.trailing, LibraryLayout.menuTarget + 4)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if book.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
            Text(book.title)
                .lineLimit(layout == .grid ? 2 : 3, reservesSpace: layout == .grid)
        }
    }

    @ViewBuilder private var identifier: some View {
        if let code {
            Text(code).font(.caption.monospaced()).foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.quaternary, in: .rect(cornerRadius: 5))
        }
    }

    @ViewBuilder private var groupNames: some View {
        if !groups.isEmpty {
            Text(groups.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    @ViewBuilder private var readingBadge: some View {
        if current {
            Text("正在读").font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 5))
        }
    }

    private var page: some View {
        HStack(spacing: 4) {
            if unavailable { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
            Text(pageLabel)
        }
        .font(layout == .grid ? .caption.monospacedDigit() : .subheadline.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

#if DEBUG
#Preview("网格与列表") {
    let first = ShelfBook(id: "1", title: "滑动窗口", pageCount: 80, isPinned: true)
    let other = ShelfBook(id: "2", title: "同名的长标题不会遮住书籍标识", pageCount: 4)
    ScrollView {
        VStack(spacing: 24) {
            HStack(alignment: .top, spacing: 16) {
                LibraryBookLabel(book: first, layout: .grid, image: nil, pageLabel: "第 25 页 / 共 80 页",
                                 current: true, unavailable: false, groups: ["算法", "在读"])
                LibraryBookLabel(book: other, layout: .grid, image: nil, pageLabel: "副本不可用",
                                 current: false, unavailable: true, code: "A7E364")
            }
            LibraryBookLabel(book: first, layout: .list, image: nil, pageLabel: "第 25 页 / 共 80 页",
                             current: true, unavailable: false, groups: ["算法", "在读"])
            LibraryBookLabel(book: other, layout: .list, image: nil, pageLabel: "副本不可用",
                             current: false, unavailable: true, code: "A7E364")
        }
        .padding()
    }
}
#endif
