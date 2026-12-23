import CryptoKit
import PDFKit

struct ShelfBook: Identifiable, Codable, Sendable, Equatable {
    let id: String
    var title: String
    let pageCount: Int?
    var customTitle: Bool?
    var originalTitleDigest: Data?
    var entryID: UUID?
    var sourceVersion: LibrarySourceVersion?
    var isPinned = false
    var importedAt: Date?
    // 修复前已无原目录，之后不能再用新目录的日期估算首次导入时间。
    var importDateUnknown: Bool?
    // 旧版只有打开 PDF 时才会入库。批量添加的新书在首次成功打开前没有阅读时间。
    var isUnopened = false

    func newTitle(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = value.libraryNameKey
        guard !key.isEmpty, key != title.libraryNameKey, !value.contains(where: \.isNewline),
              !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return value
    }

    /// 同名文件可能连页码也相同。短标识只用于展示，切书和重新排序不会改写原书名。
    static func distinguishingCodes(for books: [ShelfBook]) -> [String: String] {
        var codes: [String: String] = [:]
        for group in Dictionary(grouping: books, by: \.title.libraryNameKey).values where group.count > 1 {
            var length = 6
            while length < 64 && Set(group.map { $0.id.prefix(length) }).count < group.count {
                length += 1
            }
            for book in group {
                codes[book.id] = book.id.prefix(length).uppercased()
            }
        }
        return codes
    }

    func pageLabel(for progress: ShelfProgress) -> String {
        guard let pageCount, pageCount > 0, progress != .unavailable else { return "副本不可用" }
        if case .page(let number) = progress, (1...pageCount).contains(number) {
            return "第 \(number) 页 / 共 \(pageCount) 页"
        }
        return "进度未知 · 共 \(pageCount) 页"
    }

    static func displayTitle(_ known: String?, document: PDFDocument?, id: String) -> String {
        let embedded = document?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        for value in [known, embedded] {
            if let title = value?.trimmingCharacters(in: .whitespacesAndNewlines), !title.libraryNameKey.isEmpty { return title }
        }
        return "本地 PDF · \(id.prefix(6).uppercased())"
    }
}

extension ShelfBook {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        pageCount = try values.decodeIfPresent(Int.self, forKey: .pageCount)
        customTitle = try values.decodeIfPresent(Bool.self, forKey: .customTitle)
        if customTitle == true, let digest = try? values.decode(Data.self, forKey: .originalTitleDigest),
           digest.count == SHA256.Digest.byteCount {
            originalTitleDigest = digest
        }
        entryID = try values.decodeIfPresent(UUID.self, forKey: .entryID)
        // 封面读取和删除共用已核实的版本。缺失或损坏时重新核验，不能让整份书单失效。
        sourceVersion = try? values.decode(LibrarySourceVersion.self, forKey: .sourceVersion)
        isPinned = (try? values.decode(Bool.self, forKey: .isPinned)) ?? false
        isUnopened = (try? values.decode(Bool.self, forKey: .isUnopened)) ?? false
        if let date = try? values.decode(Date.self, forKey: .importedAt),
           date > .distantPast, date < .distantFuture {
            importedAt = date
        } else {
            importDateUnknown = try? values.decode(Bool.self, forKey: .importDateUnknown)
        }
    }
}

enum ShelfProgress: Equatable, Sendable {
    case page(Int)
    case unknown
    case unavailable
}

enum LibraryEditError: LocalizedError {
    case invalidTitle, stale, pendingInk, cleanupPending, previousCleanupPending, recoveryFailed
    case mismatchedSource(String)

    var errorDescription: String? {
        switch self {
        case .invalidTitle: "请输入与原名不同的单行书名。"
        case .stale: "这本书已发生变化，请重新打开书库再试。"
        case .mismatchedSource(let title): "《\(title)》的本机 PDF 副本与书目不符。本次没有删除任何书，请先核对副本。"
        case .pendingInk: "还有笔迹正在保存，请稍后再删除。"
        case .cleanupPending: "书目已移除，部分本机文件尚未清理。请稍后重新打开书库以继续清理。"
        case .previousCleanupPending: "上次删除的文件仍在等待清理，本书尚未删除。请稍后重新打开书库再试。"
        case .recoveryFailed: "未能还原书籍目录，文件仍在本机。请重新打开书库后再试。"
        }
    }
}

// 旧版只认识 id 和 title。删除当前书后可保留最近顺序而不指定正在读的书。
private struct LibraryIndex: Codable {
    let id: String?
    let title: String?
    let recent: [ShelfBook]?
    let lastRemoval: UUID?
    var groups: StoredGroups?
}

// 按组解码，某一项损坏不能导致书名、当前书、其他分组或删除恢复标识不可读。
private struct StoredGroups: Codable {
    let values: [LibraryGroup]

    init(_ values: [LibraryGroup]) { self.values = values }

    init(from decoder: Decoder) throws {
        struct Item: Decodable {
            let value: LibraryGroup?
            init(from decoder: Decoder) { value = try? LibraryGroup(from: decoder) }
        }
        values = (try? [Item](from: decoder))?.compactMap(\.value) ?? []
    }

    func encode(to encoder: Encoder) throws {
        try values.encode(to: encoder)
    }
}

// 只解码列表要显示的位置。卡片、聊天和笔迹的完整校验仍在打开书时由 ReaderStore 负责。
private struct ProgressHeader: Decodable {
    struct Position: Decodable {
        let pageIndex: Int
    }
    let version: Int
    let position: Position?
}

extension BookLibrary {
    private var currentURL: URL { root.appendingPathComponent("current.json") }

    static func validBookID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func fileType(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType
    }

    func checkedFolder(for id: String) throws -> URL {
        guard Self.validBookID(id) else { throw LibraryError.damaged }
        try AtomicFiles.checkType(root, .typeDirectory)
        let folder = root.appendingPathComponent(id, isDirectory: true)
        try AtomicFiles.checkType(folder, .typeDirectory)
        try AtomicFiles.checkType(folder.appendingPathComponent("reader.json"), .typeRegular)
        try AtomicFiles.checkType(folder.appendingPathComponent("ink"), .typeDirectory)
        return folder
    }

    func localSource(for id: String) throws -> URL {
        let folder = try checkedFolder(for: id)
        let file = folder.appendingPathComponent("source.pdf")
        guard try AtomicFiles.checkType(file, .typeRegular) else { throw LibraryError.damaged }
        return file
    }

    /// 缺失的副本允许清理残留记录。若副本已被替换，先确认没有混入其他书的文件。
    @discardableResult
    func verifySource(of item: ShelfBook, in directory: URL) throws -> Bool {
        let file = directory.appendingPathComponent("source.pdf")
        guard try AtomicFiles.checkType(file, .typeRegular) else { return false }
        guard let version = LibrarySourceVersion(file) else { throw LibraryError.damaged }
        if version == item.sourceVersion { return true }
        guard let handle = version.open(file) else { throw LibraryError.damaged }
        defer { try? handle.close() }
        guard try Self.digest(handle) == item.id, LibrarySourceVersion(file) == version else {
            throw LibraryEditError.mismatchedSource(item.title)
        }
        return true
    }

    private func decodeIndex(_ data: Data) throws -> LibraryIndex {
        let index = try JSONDecoder().decode(LibraryIndex.self, from: data)
        if let id = index.id {
            guard Self.validBookID(id), index.title != nil else { throw LibraryError.damaged }
        } else {
            guard index.title == nil, index.recent != nil else { throw LibraryError.damaged }
        }
        return index
    }

    func currentReference() throws -> (id: String, title: String, item: ShelfBook?)? {
        guard let data = try AtomicFiles.read(currentURL, in: root) else { return nil }
        let index = try decodeIndex(data)
        guard let id = index.id, let title = index.title else { return nil }
        return (id, title, index.recent?.first { $0.id == id })
    }

    func knownTitle(for id: String) throws -> String? {
        guard let data = try AtomicFiles.read(currentURL, in: root), let index = try? decodeIndex(data) else { return nil }
        if index.id == id { return index.title }
        return index.recent?.first { $0.id == id }?.title
    }

    func isCurrent(_ book: Book) throws -> Bool {
        guard let index = try storedIndex(), index.id == book.id,
              try localSource(for: book.id) == book.url else { return false }
        // 续读和保存分章不能只核对路径。旧书或文件版本变化时沿用删除前的内容核对。
        let item = index.recent?.first { $0.id == book.id }
            ?? ShelfBook(id: book.id, title: book.title, pageCount: book.pageCount)
        do { return try verifySource(of: item, in: book.url.deletingLastPathComponent()) }
        catch LibraryEditError.mismatchedSource { return false }
    }

    /// 老书的 PDF 可能保留了原件的日期。用书库自己创建的目录估计首次导入时间。
    private func legacyImportDate(for id: String) -> Date? {
        guard Self.validBookID(id),
              let attributes = try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(id).path),
              attributes[.type] as? FileAttributeType == .typeDirectory else { return nil }
        return attributes[.creationDate] as? Date
    }

    private func legacyBook(id: String, title: String? = nil) -> ShelfBook {
        let document = (try? localSource(for: id)).flatMap { PDFDocument(url: $0) }
        return ShelfBook(id: id, title: ShelfBook.displayTitle(title, document: document, id: id),
                         pageCount: document?.pageCount, importedAt: legacyImportDate(for: id))
    }

    private func indexedBooks(_ index: LibraryIndex) -> [ShelfBook] {
        var offsets = [String: Int]()
        var books = [ShelfBook]()
        for book in index.recent ?? [] where Self.validBookID(book.id) {
            if let offset = offsets[book.id] {
                if books[offset].title.libraryNameKey.isEmpty, !book.title.libraryNameKey.isEmpty {
                    books[offset] = book
                }
                continue
            }
            offsets[book.id] = books.count
            books.append(book)
        }
        for offset in books.indices {
            let id = books[offset].id
            // 书名损坏时只补名字。即使副本也丢失，书目身份、分组和置顶仍有效。
            if books[offset].title.libraryNameKey.isEmpty {
                books[offset].title = legacyBook(id: id, title: index.id == id ? index.title : nil).title
            }
            if books[offset].importedAt == nil && books[offset].importDateUnknown != true {
                books[offset].importedAt = legacyImportDate(for: id)
            }
        }
        if let id = index.id, books.first?.id != id {
            if let offset = books.firstIndex(where: { $0.id == id }) {
                let active = books.remove(at: offset)
                books.insert(active, at: 0)
            } else {
                books.insert(legacyBook(id: id, title: index.title), at: 0)
            }
        }
        return books
    }

    private func indexForUpdate() throws -> LibraryIndex? {
        guard let data = try AtomicFiles.read(currentURL, in: root) else { return nil }
        if let index = try? decodeIndex(data) { return index }
        // 修复损坏的指针之前保留原始数据。
        let backup = root.appendingPathComponent("current-\(UUID().uuidString).json")
        try AtomicFiles.write(data, to: backup)
        return nil
    }

    private func storedIndex() throws -> LibraryIndex? {
        guard let data = try AtomicFiles.read(currentURL, in: root) else { return nil }
        return try? decodeIndex(data)
    }

    func lastRemovalToken() throws -> UUID? {
        // 删除提交标识独立于其他书目的解码，避免在提交后、暂存目录改名前中断时误还原。
        struct RemovalMarker: Decodable { let lastRemoval: UUID? }
        guard let data = try AtomicFiles.read(currentURL, in: root) else { return nil }
        return try? JSONDecoder().decode(RemovalMarker.self, from: data).lastRemoval
    }

    func saveShelf(_ books: [ShelfBook], currentID: String?, removal: UUID? = nil,
                   groups: [LibraryGroup]? = nil) throws {
        let active = currentID.flatMap { id in books.first { $0.id == id } }
        let previous = try storedIndex()
        let previousRemoval = previous == nil ? try lastRemovalToken() : previous?.lastRemoval
        let retained = groups ?? LibraryGroup.retained(previous?.groups?.values ?? [], for: books)
        let index = LibraryIndex(id: active?.id, title: active?.title, recent: books,
                                 lastRemoval: removal ?? previousRemoval,
                                 groups: retained.isEmpty ? nil : StoredGroups(retained))
        let data = try JSONEncoder().encode(index)
        try Task.checkCancellation()
        try writeCurrent(data, currentURL)
    }

    func editableShelf(for item: ShelfBook) throws -> (books: [ShelfBook], offset: Int, currentID: String?) {
        let books = try shelf()
        guard Self.validBookID(item.id), let offset = books.firstIndex(of: item) else { throw LibraryEditError.stale }
        return (books, offset, try indexForUpdate()?.id)
    }

    /// 只按已核对的书目删除。相同 PDF 删后重导的 entryID 不同，旧确认不能作用于新书。
    func shelfAfterRemoving(_ confirmed: [ShelfBook]) throws -> (books: [ShelfBook], currentID: String?) {
        var targets = [String: ShelfBook]()
        guard !confirmed.isEmpty else { throw LibraryEditError.stale }
        for item in confirmed {
            guard Self.validBookID(item.id), targets.updateValue(item, forKey: item.id) == nil else {
                throw LibraryEditError.stale
            }
        }
        var remaining = [ShelfBook]()
        for book in try shelf() {
            if let target = targets.removeValue(forKey: book.id) {
                guard book == target else { throw LibraryEditError.stale }
            } else {
                remaining.append(book)
            }
        }
        guard targets.isEmpty else { throw LibraryEditError.stale }
        return (remaining, try indexForUpdate()?.id)
    }

    func rename(_ item: ShelfBook, to title: String) throws -> [ShelfBook] {
        guard let name = item.newTitle(title) else { throw LibraryEditError.invalidTitle }
        var state = try editableShelf(for: item)
        // 只在首次改名时保留摘要，不把旧版改过的别名当作导入原题。
        if item.customTitle != true {
            state.books[state.offset].originalTitleDigest = PDFText.titleDigest(item.title, bookID: item.id)
        }
        state.books[state.offset].title = name
        state.books[state.offset].customTitle = true
        try saveShelf(state.books, currentID: state.currentID)
        return state.books
    }

    func setPinned(_ pinned: Bool, for item: ShelfBook) throws -> [ShelfBook] {
        var state = try editableShelf(for: item)
        guard item.isPinned != pinned else { return state.books }
        state.books[state.offset].isPinned = pinned
        try saveShelf(state.books, currentID: state.currentID)
        return state.books
    }

    func makeCurrent(_ candidate: Book, install: () throws -> Date? = { nil }) throws -> Book {
        var book = candidate
        let index = try indexForUpdate()
        var recent = index.map(indexedBooks) ?? []
        // 先用旧书单核对归属，防止损坏记录中的孤立标识在同一 PDF 重导后重新生效。
        let groups = LibraryGroup.retained(index?.groups?.values ?? [], for: recent)
        let previous = recent.first { $0.id == book.id }
        // 先读完旧书单再安装副本。即使原目录丢失，修复时间也不能冒充首次导入时间。
        let installedAt = try install()
        let importedAt: Date?
        if let previous {
            importedAt = previous.importedAt
            book.applyRename(previous)
        } else {
            importedAt = installedAt ?? legacyImportDate(for: book.id)
        }
        recent.removeAll { $0.id == book.id }
        // 同一份 PDF 删除后再导入时，旧的操作确认不能作用于新记录。
        recent.insert(ShelfBook(id: book.id, title: book.title, pageCount: book.pageCount,
                                customTitle: previous?.customTitle, originalTitleDigest: previous?.originalTitleDigest,
                                entryID: previous?.entryID ?? UUID(),
                                sourceVersion: LibrarySourceVersion(book.url), isPinned: previous?.isPinned ?? false,
                                importedAt: importedAt, importDateUnknown: importedAt == nil ? true : nil), at: 0)
        try saveShelf(recent, currentID: book.id, groups: groups)
        return book
    }

    func shelf() throws -> [ShelfBook] {
        try catalog().books
    }

    func updateGroups(_ edit: LibraryGroupEdit, from snapshot: LibraryCatalog) throws -> LibraryCatalog {
        let current = try catalog()
        guard current == snapshot else { throw LibraryGroupError.stale }
        let updated = try current.applying(edit)
        if try !AtomicFiles.checkType(root, .typeDirectory) { try prepareLibraryRoot() }
        try saveShelf(updated.books, currentID: indexForUpdate()?.id, groups: updated.groups)
        return updated
    }

    func catalog() throws -> LibraryCatalog {
        try Task.checkCancellation()
        guard try AtomicFiles.checkType(root, .typeDirectory) else { return LibraryCatalog(books: []) }
        try recoverDeletion()
        let index = try? storedIndex()
        let known = index.map(indexedBooks) ?? []
        let ids = Set(known.map(\.id))
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])
        var older: [(ShelfBook, Date)] = []
        for folder in folders {
            try Task.checkCancellation()
            let id = folder.lastPathComponent
            guard !ids.contains(id), let file = try? localSource(for: id) else { continue }
            let record = folder.appendingPathComponent("reader.json")
            let modified = fileType(record) == .typeRegular ? record : file
            let date = try? modified.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            older.append((legacyBook(id: id), date ?? .distantPast))
        }
        older.sort { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }
        return LibraryCatalog(books: known + older.map(\.0), groups: index?.groups?.values ?? [])
    }

    func progress(for item: ShelfBook) -> ShelfProgress {
        guard !Task.isCancelled, let source = try? localSource(for: item.id),
              let count = item.pageCount, count > 0 else { return .unavailable }
        let record = source.deletingLastPathComponent().appendingPathComponent("reader.json")
        do {
            if let type = fileType(record), type != .typeRegular { return .unknown }
            let data = try Data(contentsOf: record, options: .mappedIfSafe)
            let header = try JSONDecoder().decode(ProgressHeader.self, from: data)
            let page = header.position?.pageIndex ?? 0
            guard header.version == 1, (0..<count).contains(page) else { return .unknown }
            return .page(page + 1)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .page(1)
        } catch {
            return .unknown
        }
    }
}
