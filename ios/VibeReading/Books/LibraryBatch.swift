import Foundation

struct LibraryShelfState: Sendable {
    enum Phase: Sendable {
        case loading
        case failed
        case loaded(LibraryCatalog)
    }

    // 从核对页返回时可能暂时读不到书库。保留勾选供重试，只有确认空库后才退出选择。
    var phase = Phase.loading {
        didSet {
            if case .loaded(let catalog) = phase, catalog.books.isEmpty { selection = nil }
        }
    }
    var selection: LibrarySelection?

    var canAddPDF: Bool {
        if case .loading = phase { return false }
        return selection == nil
    }
}

/// 勾选属于这次书库操作。筛选只改变「全选」的范围，不会清空其他书的勾选。
struct LibrarySelection: Sendable {
    private(set) var ids = Set<String>()

    mutating func toggle(_ id: String) {
        if !ids.insert(id).inserted { ids.remove(id) }
    }

    func summary(in visible: [ShelfBook]) -> (allSelected: Bool, hiddenCount: Int) {
        let count = visible.count { ids.contains($0.id) }
        return (!visible.isEmpty && count == visible.count, ids.count - count)
    }

    mutating func toggleAll(in visible: [ShelfBook]) {
        if summary(in: visible).allSelected {
            ids.subtract(visible.map(\.id))
        } else {
            ids.formUnion(visible.map(\.id))
        }
    }

    func review(in catalog: LibraryCatalog, visible: [ShelfBook],
                sort: LibrarySort, currentID: String?) -> LibraryDeletionReview? {
        guard !ids.isEmpty else { return nil }
        let books = catalog.books.filter { ids.contains($0.id) }
        guard books.count == ids.count else { return nil }
        return LibraryDeletionReview(books: sort.ordered(books), codes: catalog.codes,
                                     hiddenIDs: ids.subtracting(visible.map(\.id)),
                                     currentID: currentID.flatMap { ids.contains($0) ? $0 : nil })
    }
}

/// 确认页与实际提交共用同一份完整书目，不在按下删除时重新解析当前结果。
struct LibraryDeletionReview: Identifiable, Sendable {
    static let warning = "将删除所选书籍的本机 PDF 副本、分组归属、阅读进度、手动分章、章节整理、卡片、对话、草稿和手写。讲解草稿、历次讲解、录音和录屏也会一并删除。原始 PDF 不受影响。此操作无法撤销。"

    let id = UUID()
    let books: [ShelfBook]
    let codes: [String: String]
    let hiddenIDs: Set<String>
    let currentID: String?
}

/// 每个组只保存用户明确要求的改动。没有选择的组保留各书原来的归属。
struct LibraryGroupBatch: Sendable {
    enum Action: Hashable, Sendable { case keep, join, leave }

    let bookIDs: Set<String>
    private(set) var changes = [UUID: Action]()
    private(set) var additions = [LibraryGroup]()

    func count(in group: LibraryGroup) -> Int {
        group.bookIDs.intersection(bookIDs).count
    }

    mutating func set(_ action: Action, for group: LibraryGroup) {
        let count = count(in: group)
        if action == .keep || (action == .join && count == bookIDs.count) || (action == .leave && count == 0) {
            changes.removeValue(forKey: group.id)
        } else {
            changes[group.id] = action
        }
    }

    mutating func add(_ group: LibraryGroup) {
        additions.append(group)
        changes[group.id] = .join
    }
}
