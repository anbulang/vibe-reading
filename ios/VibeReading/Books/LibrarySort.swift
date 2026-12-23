import Foundation

/// 排序只作用于展示结果。书单按成功打开的顺序保存，尚未打开的书按入库顺序追加。
struct LibrarySort: RawRepresentable, Hashable, Sendable {
    enum Field: String, CaseIterable, Sendable { case recent, title, imported }

    let field: Field
    var reversed: Bool

    init(_ field: Field = .recent, reversed: Bool = false) {
        self.field = field
        self.reversed = reversed
    }

    var rawValue: String { field.rawValue + (reversed ? ".reverse" : "") }

    init?(rawValue: String) {
        let suffix = ".reverse"
        let reversed = rawValue.hasSuffix(suffix)
        let name = reversed ? String(rawValue.dropLast(suffix.count)) : rawValue
        guard let field = Field(rawValue: name) else { return nil }
        self.init(field, reversed: reversed)
    }

    static func preferenceKey(for root: URL) -> String {
        LibraryPreference.key("sort", for: root)
    }

    func ordered(_ books: [ShelfBook]) -> [ShelfBook] {
        let result: [ShelfBook]
        switch field {
        case .recent:
            var history = books.filter { !$0.isUnopened }
            if reversed { history.reverse() }
            history.append(contentsOf: books.lazy.filter(\.isUnopened))
            result = history
        case .title:
            let locale = Locale.current
            result = books.sorted { a, b in
                let order = a.title.compare(b.title, options: [.numeric, .caseInsensitive, .widthInsensitive],
                                            locale: locale)
                if order == .orderedSame { return a.id < b.id }
                return order == (reversed ? .orderedDescending : .orderedAscending)
            }
        case .imported:
            result = books.sorted { a, b in
                if a.importedAt == b.importedAt { return a.id < b.id }
                guard let left = a.importedAt else { return false }
                guard let right = b.importedAt else { return true }
                return reversed ? left < right : left > right
            }
        }
        // 反向只改变每一段内部的顺序，置顶书仍在前，未知时间仍在本段最后。
        guard result.contains(where: \.isPinned) else { return result }
        return result.filter(\.isPinned) + result.filter { !$0.isPinned }
    }
}
