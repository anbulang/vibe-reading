import SwiftUI

enum LibraryGroupRoute: Hashable, Identifiable {
    case manage
    case name(UUID?)
    case books(UUID)
    case membership(String)
    case batch(Set<String>, hiddenCount: Int)

    var id: Self { self }
}

/// 只有写入成功时才发布新书单。编辑成员、设置分组和输入名称共用同一个保存入口。
struct LibraryGroupEditor: View {
    let route: LibraryGroupRoute
    let library: BookLibrary
    let sort: LibrarySort
    let onChange: (LibraryCatalog) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var catalog: LibraryCatalog
    @State private var detail: LibraryGroupRoute?
    @State private var deleting: LibraryGroup?
    @State private var saving = false
    @State private var failure: String?

    init(route: LibraryGroupRoute, catalog: LibraryCatalog, library: BookLibrary, sort: LibrarySort,
         onChange: @escaping (LibraryCatalog) -> Void) {
        self.route = route
        self.library = library
        self.sort = sort
        self.onChange = onChange
        _catalog = State(initialValue: catalog)
    }

    var body: some View {
        editor(route)
            .interactiveDismissDisabled(saving || detail != nil || route != .manage)
            .navigationDestination(item: $detail) { editor($0) }
    }

    private func editor(_ destination: LibraryGroupRoute) -> some View {
        page(destination)
            .navigationBarBackButtonHidden()
            .disabled(saving)
            .overlay {
                if saving {
                    ProgressView("正在保存分组…")
                        .padding(24)
                        .background(.regularMaterial, in: .rect(cornerRadius: 18))
                }
            }
            .alert("分组未保存", isPresented: Binding(
                get: { (detail ?? route) == destination && failure != nil },
                set: { if !$0 { failure = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: { Text(failure ?? "") }
    }

    @ViewBuilder private func page(_ destination: LibraryGroupRoute) -> some View {
        switch destination {
        case .manage:
            manager
        case .name(let id):
            let original = catalog.groups.first { $0.id == id }
            GroupNameForm(groups: catalog.groups, original: original) { name in
                save(id.map { .rename($0, to: name) } ?? .create(name))
            }
        case .books(let id):
            if let group = catalog.groups.first(where: { $0.id == id }) {
                GroupBooksEditor(catalog: catalog, group: group, sort: sort) { ids in
                    save(.books(id, ids))
                }
            }
        case .membership(let id):
            if let book = catalog.books.first(where: { $0.id == id }) {
                BookGroupsEditor(catalog: catalog, book: book) { edit in save(edit) }
            }
        case .batch(let ids, let hiddenCount):
            LibraryBatchGroupEditor(groups: catalog.groups, bookIDs: ids, hiddenCount: hiddenCount) { draft in
                save(.batch(draft))
            }
        }
    }

    private var manager: some View {
        Group {
            if catalog.groups.isEmpty {
                ContentUnavailableView("还没有分组", systemImage: "folder",
                                       description: Text("新建分组后，可以按主题或阅读计划整理书籍。"))
            } else {
                List {
                    Section {
                        ForEach(catalog.groups) { group in
                            HStack(spacing: 10) {
                                Button { detail = .books(group.id) } label: {
                                    HStack {
                                        Image(systemName: "folder").foregroundStyle(Color.accentColor)
                                        Text(group.name).multilineTextAlignment(.leading)
                                        Spacer(minLength: 8)
                                        Text("\(group.bookIDs.count) 本")
                                            .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(group.name)
                                .accessibilityValue("\(group.bookIDs.count) 本")
                                .accessibilityHint("编辑组内书籍")
                                .accessibilityIdentifier("groups.row.\(group.id)")
                                Menu {
                                    Button("重命名分组", systemImage: "pencil") { detail = .name(group.id) }
                                    Button("删除分组", systemImage: "trash", role: .destructive) { deleting = group }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.title2)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("管理分组「\(group.name)」")
                                .accessibilityIdentifier("groups.actions.\(group.id)")
                            }
                        }
                    } footer: {
                        Text("点分组选择书籍。一本书可以放进多个分组。")
                    }
                }
            }
        }
        .alert("删除分组「\(deleting?.name ?? "")」？",
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { group in
            Button("取消", role: .cancel) { }
            Button("删除分组", role: .destructive) { save(.delete(group.id), closeEditor: false) }
        } message: { group in
            Text("只删除这个分组。组内的 \(group.bookIDs.count) 本书及其进度和笔记都会保留。其他分组不受影响。")
        }
        .navigationTitle("管理分组")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }.accessibilityIdentifier("groups.done")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("新建分组", systemImage: "folder.badge.plus") { detail = .name(nil) }
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("groups.new")
            }
        }
    }

    private func save(_ edit: LibraryGroupEdit, closeEditor: Bool = true) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let updated = try await library.updateGroups(edit, from: catalog)
                catalog = updated
                onChange(updated)
                if closeEditor {
                    if detail == nil { dismiss() } else { detail = nil }
                }
            } catch is CancellationError {
            } catch let issue as LibraryGroupError {
                failure = issue.localizedDescription
            } catch {
                failure = "请检查本机可用空间和文件后重试。"
            }
        }
    }
}

struct GroupNameForm: View {
    let groups: [LibraryGroup]
    let original: LibraryGroup?
    let addingToDraft: Bool
    let confirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var input: String

    init(groups: [LibraryGroup], original: LibraryGroup? = nil, addingToDraft: Bool = false,
         confirm: @escaping (String) -> Void) {
        self.groups = groups
        self.original = original
        self.addingToDraft = addingToDraft
        self.confirm = confirm
        _input = State(initialValue: original?.name ?? "")
    }

    var body: some View {
        let checked = Result { try LibraryGroup.checkedName(input, in: groups, except: original?.id) }
        let name = try? checked.get()
        let submit = {
            if let name, name != original?.name { confirm(name) }
        }
        Form {
            Section {
                TextField("分组名称", text: $input)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .accessibilityIdentifier("groups.name")
            } footer: {
                if case .failure(let problem) = checked, !input.isEmpty {
                    Text(problem.localizedDescription).foregroundStyle(.red)
                } else if addingToDraft {
                    Text("添加后会自动选中，保存书籍分组时生效。")
                }
            }
        }
        .navigationTitle(original == nil ? "新建分组" : "重命名分组")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.accessibilityIdentifier("groups.name.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(addingToDraft ? "添加" : "保存", action: submit)
                    .disabled(name == nil || name == original?.name)
                    .accessibilityIdentifier("groups.name.confirm")
            }
        }
        .onAppear { focused = true }
    }
}

private struct BookGroupsEditor: View {
    let catalog: LibraryCatalog
    let book: ShelfBook
    let save: (LibraryGroupEdit) -> Void
    private let original: Set<UUID>
    @State private var selected: Set<UUID>
    @State private var additions: [LibraryGroup] = []
    @State private var creating = false

    init(catalog: LibraryCatalog, book: ShelfBook, save: @escaping (LibraryGroupEdit) -> Void) {
        self.catalog = catalog
        self.book = book
        self.save = save
        original = Set(catalog.groups(for: book.id).map(\.id))
        _selected = State(initialValue: original)
    }

    var body: some View {
        List {
            Section {
                Button("新建分组", systemImage: "folder.badge.plus") { creating = true }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("groups.new")
                ForEach(additions + catalog.groups) { group in
                    let isNew = additions.contains { $0.id == group.id }
                    GroupChoiceRow(name: group.name, detail: isNew ? "新建" : nil, id: group.id,
                                   selection: $selected)
                        .accessibilityIdentifier("groups.choice.\(group.id)")
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title).font(.headline).foregroundStyle(.primary)
                    if let code = catalog.codes[book.id] { Text(code).monospaced() }
                }
                .textCase(nil)
            } footer: {
                Text("可勾选多个分组。只创建勾选的新分组。取消全部勾选后，这本书会归入「未分组」。")
            }
        }
        .navigationDestination(isPresented: $creating) {
            GroupNameForm(groups: catalog.groups + additions, addingToDraft: true) { name in
                guard creating else { return }
                let group = LibraryGroup(name: name)
                additions.append(group)
                selected.insert(group.id)
                creating = false
            }
        }
        .navigationTitle("设置分组")
        .modifier(GroupSelectionActions(changed: selected != original) {
            save(.membership(book.id, selected, adding: additions))
        })
    }
}

private struct GroupBooksEditor: View {
    let catalog: LibraryCatalog
    let group: LibraryGroup
    let sort: LibrarySort
    let save: (Set<String>) -> Void
    @State private var selected: Set<String>
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    init(catalog: LibraryCatalog, group: LibraryGroup, sort: LibrarySort, save: @escaping (Set<String>) -> Void) {
        self.catalog = catalog
        self.group = group
        self.sort = sort
        self.save = save
        _selected = State(initialValue: group.bookIDs)
    }

    var body: some View {
        let matches = catalog.visible(in: .all, matching: LibrarySearch(query), sort: sort)
        VStack(spacing: 0) {
            HStack {
                Text(group.name).font(.headline).lineLimit(2)
                Spacer(minLength: 8)
                Text("已选 \(selected.count) 本").foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            if !catalog.books.isEmpty {
                LibrarySearchField(query: $query, focused: $searchFocused, identifier: "groups.search")
                    .frame(maxWidth: 360)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            if catalog.books.isEmpty {
                ContentUnavailableView("书库还没有书", systemImage: "books.vertical",
                                       description: Text("在书库导入 PDF 后，可以在这里选择书籍。"))
            } else if matches.isEmpty {
                ContentUnavailableView {
                    Label("没有匹配的书", systemImage: "magnifyingglass")
                } actions: {
                    Button("清除搜索") { query = "" }
                }
            } else {
                List(matches) { book in
                    let detail = [book.isPinned ? "已置顶" : nil, catalog.codes[book.id]].compactMap { $0 }
                    GroupChoiceRow(name: book.title, detail: detail.isEmpty ? nil : detail.joined(separator: " · "), id: book.id,
                                   selection: $selected)
                        .accessibilityIdentifier("groups.member.\(book.id)")
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("选择书籍")
        .modifier(GroupSelectionActions(changed: selected != group.bookIDs) { save(selected) })
    }
}

struct GroupSelectionActions: ViewModifier {
    let changed: Bool
    let save: () -> Void
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("groups.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(!changed)
                        .accessibilityIdentifier("groups.save")
                }
            }
    }
}

private struct GroupChoiceRow<ID: Hashable>: View {
    let name: String
    let detail: String?
    let id: ID
    @Binding var selection: Set<ID>

    var body: some View {
        let checked = selection.contains(id)
        Button {
            if !selection.insert(id).inserted { selection.remove(id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(checked ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).multilineTextAlignment(.leading)
                    if let detail { Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}
