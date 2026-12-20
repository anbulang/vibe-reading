import SwiftUI

struct LibraryBatchBar: View {
    let count: Int
    let hiddenCount: Int
    let group: () -> Void
    let review: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if hiddenCount > 0 {
                Text("已选书籍中有 \(hiddenCount) 本不在当前结果中")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
                    .accessibilityIdentifier("library.batch.hidden")
            }
            HStack {
                Button(action: group) {
                    Label("分组", systemImage: "folder")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("library.batch.groups")
                Spacer()
                Button(role: .destructive, action: review) {
                    Label("删除", systemImage: "trash")
                        .frame(minHeight: 44)
                }
                .accessibilityHint("先核对全部所选书籍")
                .accessibilityIdentifier("library.batch.delete")
            }
            .buttonStyle(.borderless)
            .padding(.vertical, 4)
            .disabled(count == 0)
        }
        .padding(.horizontal, 20)
        .background(.bar)
    }
}

struct LibraryBatchGroupEditor: View {
    let groups: [LibraryGroup]
    let hiddenCount: Int
    let save: (LibraryGroupBatch) -> Void
    @State private var draft: LibraryGroupBatch
    @State private var creating = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(groups: [LibraryGroup], bookIDs: Set<String>, hiddenCount: Int,
         save: @escaping (LibraryGroupBatch) -> Void) {
        self.groups = groups
        self.hiddenCount = hiddenCount
        self.save = save
        _draft = State(initialValue: LibraryGroupBatch(bookIDs: bookIDs))
    }

    var body: some View {
        List {
            Section {
                Button("新建分组", systemImage: "folder.badge.plus") { creating = true }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("groups.new")
                ForEach(draft.additions) { row($0, new: true) }
                ForEach(groups) { row($0, new: false) }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已选 \(draft.bookIDs.count) 本").font(.headline).foregroundStyle(.primary)
                    if hiddenCount > 0 { Text("其中 \(hiddenCount) 本不在当前结果中") }
                    Text("只更改指定的分组，其他归属保持不变。")
                }
                .textCase(nil)
            }
        }
        .navigationTitle("批量分组")
        .navigationDestination(isPresented: $creating) {
            GroupNameForm(groups: groups + draft.additions, addingToDraft: true) { name in
                guard creating else { return }
                draft.add(LibraryGroup(name: name))
                creating = false
            }
        }
        .modifier(GroupSelectionActions(changed: !draft.changes.isEmpty) { save(draft) })
    }

    private func row(_ group: LibraryGroup, new: Bool) -> some View {
        let count = draft.count(in: group)
        let action = Binding(get: { draft.changes[group.id] ?? .keep }, set: { draft.set($0, for: group) })
        let picker = Picker(group.name, selection: action) {
            Text(new ? "不创建" : "不变").tag(LibraryGroupBatch.Action.keep)
            if count < draft.bookIDs.count {
                Text(new ? "创建并加入" : "全部加入").tag(LibraryGroupBatch.Action.join)
            }
            if count > 0 {
                Text("全部移出").tag(LibraryGroupBatch.Action.leave)
            }
        }
        .labelsHidden()
        .accessibilityLabel("分组「\(group.name)」")
        .accessibilityIdentifier("groups.batch.\(group.id)")
        return VStack(alignment: .leading, spacing: 6) {
            Text(group.name).font(.headline)
            Group {
                if new { Text("新建分组") }
                else { Text("已加入 \(count) / \(draft.bookIDs.count) 本") }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if typeSize.isAccessibilitySize {
                picker.pickerStyle(.menu).frame(minHeight: 44)
            } else {
                picker.pickerStyle(.segmented).frame(minHeight: 44)
            }
        }
        .padding(.vertical, 4)
    }
}

/// 单书和多选删除共用同一份范围说明。
extension LibraryDeletionReview {
    static let warning = "将删除所选书籍的本机 PDF 副本、分组归属、阅读进度、手动分章、卡片、对话、草稿和手写。原始 PDF 不受影响。此操作无法撤销。"
}

struct LibraryBatchDeletionSheet: View {
    let review: LibraryDeletionReview
    let session: ReaderSession
    let didDelete: ([ShelfBook]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var deleting = false
    @State private var committed = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            LibraryDeletionList(review: review)
                .navigationTitle("确认删除")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                            .accessibilityIdentifier("library.batch.delete.cancel")
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Button(role: .destructive, action: remove) {
                        Text("删除 \(review.books.count) 本书")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .accessibilityIdentifier("library.batch.delete.confirm")
                    .padding()
                    .background(.bar)
                }
        }
        .disabled(deleting || committed)
        .interactiveDismissDisabled(deleting)
        .overlay {
            if deleting {
                ProgressView("正在删除…")
                    .padding(24)
                    .background(.regularMaterial, in: .rect(cornerRadius: 18))
            }
        }
        .alert(committed ? "清理尚未完成" : "未能删除",
               isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("知道了", role: .cancel) { if committed { dismiss() } }
        } message: { Text(issue ?? "") }
    }

    private func remove() {
        guard !deleting, !committed else { return }
        deleting = true
        Task {
            defer { deleting = false }
            do {
                let result = try await session.deleteBooks(review.books)
                committed = true
                didDelete(result.books)
                if result.cleanupPending { issue = LibraryEditError.cleanupPending.localizedDescription }
                else { dismiss() }
            } catch is CancellationError {
            } catch LibraryEditError.stale {
                issue = "所选书籍已发生变化。请重新打开书库，核对后再试。"
            } catch LibraryEditError.previousCleanupPending {
                issue = "上次删除的文件仍在等待清理，本次所选书籍尚未删除。请稍后重新打开书库。"
            } catch let error as LibraryEditError {
                issue = error.localizedDescription
            } catch let error as LibraryError where error == .busy || error == .unsaved {
                issue = error.localizedDescription
            } catch {
                issue = "书库未能更新，请检查本机可用空间和文件后重试。"
            }
        }
    }
}

private struct LibraryDeletionList: View {
    let review: LibraryDeletionReview

    var body: some View {
        List {
            Section {
                Text(LibraryDeletionReview.warning)
                    .accessibilityIdentifier("library.batch.warning")
                if review.currentID != nil {
                    Label("包含正在读的书，删除后将关闭阅读器。", systemImage: "book")
                }
                if !review.hiddenIDs.isEmpty {
                    Label("其中 \(review.hiddenIDs.count) 本不在当前结果中，也将删除。", systemImage: "eye.slash")
                }
            }
            Section("将删除以下 \(review.books.count) 本书") {
                ForEach(review.books) { book in
                    let detail = [review.codes[book.id], book.id == review.currentID ? "正在读" : nil,
                                  review.hiddenIDs.contains(book.id) ? "不在当前结果中" : nil].compactMap { $0 }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(book.title).font(.headline)
                        if !detail.isEmpty {
                            Text(detail.joined(separator: " · "))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(([book.title] + detail).joined(separator: "，"))
                    .accessibilityIdentifier("library.batch.review.\(book.id)")
                }
            }
        }
    }
}

#if DEBUG
#Preview("批量分组") {
    NavigationStack {
        LibraryBatchGroupEditor(groups: [LibraryGroup(name: "课程", bookIDs: ["1"])],
                                bookIDs: ["1", "2"], hiddenCount: 1) { _ in }
    }
}

#Preview("核对删除书目") {
    let books = [ShelfBook(id: "aaaaaa01", title: "笔记", pageCount: 2),
                 ShelfBook(id: "aaaaaa02", title: "笔记", pageCount: 3)]
    LibraryDeletionList(review: LibraryDeletionReview(books: books, codes: ShelfBook.distinguishingCodes(for: books),
                                                      hiddenIDs: ["aaaaaa01"], currentID: "aaaaaa02"))
}
#endif
