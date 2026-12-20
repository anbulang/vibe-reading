import Foundation

struct LibraryGroup: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var bookIDs: Set<String> = []

    /// 删书时同步移除成员，空组仍归读者所有。读入旧数据时也过滤无效引用。
    static func retained(_ groups: [LibraryGroup], for books: [ShelfBook]) -> [LibraryGroup] {
        guard !groups.isEmpty else { return [] }
        let available = Set(books.map(\.id))
        var seen = Set<UUID>()
        var names = Set<String>()
        return groups.compactMap { group in
            guard let name = try? checkedName(group.name, in: []), !seen.contains(group.id),
                  names.insert(nameKey(name)).inserted else { return nil }
            seen.insert(group.id)
            var valid = group
            valid.name = name
            valid.bookIDs.formIntersection(available)
            return valid
        }
    }

    private static func nameKey(_ name: String) -> String {
        // 粘贴时带入的不可见边界不能伪装成系统分类。保留字间连接符和组合表情。
        let scalars = name.unicodeScalars
        func visible(_ scalar: Unicode.Scalar) -> Bool {
            !scalar.properties.isWhitespace && !scalar.properties.isDefaultIgnorableCodePoint
        }
        guard let first = scalars.firstIndex(where: visible), let last = scalars.lastIndex(where: visible)
        else { return "" }
        return String(scalars[first...last]).folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    static func checkedName(_ input: String, in groups: [LibraryGroup], except id: UUID? = nil) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = nameKey(name)
        guard !key.isEmpty, !name.contains(where: \.isNewline),
              !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { throw LibraryGroupError.invalidName }
        guard key != "全部", key != "未分组" else { throw LibraryGroupError.reservedName }
        guard !groups.contains(where: { $0.id != id && nameKey($0.name) == key })
        else { throw LibraryGroupError.duplicateName }
        return name
    }
}

enum LibraryScope: Hashable, Sendable {
    case all, ungrouped, group(UUID)
}

enum LibraryGroupEdit: Sendable {
    case create(String)
    case rename(UUID, to: String)
    case delete(UUID)
    case books(UUID, Set<String>)
    case membership(String, Set<UUID>, adding: [LibraryGroup] = [])
    case batch(LibraryGroupBatch)
}

enum LibraryGroupError: LocalizedError {
    case invalidName, reservedName, duplicateName, stale

    var errorDescription: String? {
        switch self {
        case .invalidName: "请输入非空的单行分组名称。"
        case .reservedName: "「全部」和「未分组」是书库自带的分类，请换个名称。"
        case .duplicateName: "已有同名分组，请换个名称。"
        case .stale: "书库已发生变化，请重新打开书库后再试。"
        }
    }
}

/// 分组只记录书籍标识。显示顺序和同名标识始终由完整书单决定。
struct LibraryCatalog: Sendable, Equatable {
    let books: [ShelfBook]
    let groups: [LibraryGroup]
    let codes: [String: String]
    private let grouped: Set<String>
    var ungroupedCount: Int { books.count - grouped.count }

    init(books: [ShelfBook], groups: [LibraryGroup] = []) {
        self.books = books
        self.groups = LibraryGroup.retained(groups, for: books)
        codes = ShelfBook.distinguishingCodes(for: books)
        grouped = self.groups.reduce(into: Set<String>()) { $0.formUnion($1.bookIDs) }
    }

    func groups(for bookID: String) -> [LibraryGroup] {
        groups.filter { $0.bookIDs.contains(bookID) }
    }

    func resolved(_ scope: LibraryScope) -> LibraryScope {
        if case .group(let id) = scope, !groups.contains(where: { $0.id == id }) { return .all }
        return scope
    }

    func visible(in scope: LibraryScope, matching query: LibrarySearch = LibrarySearch(""),
                 sort: LibrarySort = LibrarySort()) -> [ShelfBook] {
        let scoped: [ShelfBook]
        switch scope {
        case .all: scoped = books
        case .ungrouped: scoped = books.filter { !grouped.contains($0.id) }
        case .group(let id):
            guard let group = groups.first(where: { $0.id == id }) else { return [] }
            scoped = books.filter { group.bookIDs.contains($0.id) }
        }
        return sort.ordered(query.filter(scoped))
    }

    func applying(_ edit: LibraryGroupEdit) throws -> LibraryCatalog {
        var updated = groups
        func index(_ id: UUID) throws -> Int {
            guard let offset = groups.firstIndex(where: { $0.id == id }) else { throw LibraryGroupError.stale }
            return offset
        }
        // 新组先留在草稿中，取消后不落盘。单本和批量归类共用同一校验。
        func createDrafts(_ additions: [LibraryGroup], selected: Set<UUID>) throws {
            for var group in additions where selected.contains(group.id) {
                guard group.bookIDs.isEmpty, !updated.contains(where: { $0.id == group.id }) else {
                    throw LibraryGroupError.stale
                }
                group.name = try LibraryGroup.checkedName(group.name, in: updated)
                updated.append(group)
            }
        }
        switch edit {
        case .create(let input):
            updated.append(LibraryGroup(name: try LibraryGroup.checkedName(input, in: groups)))
        case .rename(let id, let input):
            let offset = try index(id)
            updated[offset].name = try LibraryGroup.checkedName(input, in: groups, except: id)
        case .delete(let id):
            updated.remove(at: try index(id))
        case .books(let id, let ids):
            guard ids.isSubset(of: Set(books.map(\.id))) else { throw LibraryGroupError.stale }
            updated[try index(id)].bookIDs = ids
        case .membership(let bookID, let selected, let additions):
            guard books.contains(where: { $0.id == bookID }) else { throw LibraryGroupError.stale }
            try createDrafts(additions, selected: selected)
            guard selected.isSubset(of: Set(updated.map(\.id))) else { throw LibraryGroupError.stale }
            for offset in updated.indices {
                if selected.contains(updated[offset].id) {
                    updated[offset].bookIDs.insert(bookID)
                } else {
                    updated[offset].bookIDs.remove(bookID)
                }
            }
        case .batch(let batch):
            guard !batch.bookIDs.isEmpty, batch.bookIDs.isSubset(of: Set(books.map(\.id))) else {
                throw LibraryGroupError.stale
            }
            let joined = Set(batch.changes.compactMap { $0.value == .join ? $0.key : nil })
            try createDrafts(batch.additions, selected: joined)
            guard Set(batch.changes.keys).isSubset(of: Set(updated.map(\.id))) else { throw LibraryGroupError.stale }
            for offset in updated.indices {
                switch batch.changes[updated[offset].id] ?? .keep {
                case .join: updated[offset].bookIDs.formUnion(batch.bookIDs)
                case .leave: updated[offset].bookIDs.subtract(batch.bookIDs)
                case .keep: continue
                }
            }
        }
        return LibraryCatalog(books: books, groups: updated)
    }
}
