import PDFKit

struct ShelfBook: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let title: String
    let pageCount: Int?

    /// 同名文件可能连页码也相同。短标识只用于列表，切书和重新排序不会改写原书名。
    static func distinguishingCodes(for books: [ShelfBook]) -> [String: String] {
        var codes: [String: String] = [:]
        for group in Dictionary(grouping: books, by: \.title).values where group.count > 1 {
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
            if let title = value?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        }
        return "本地 PDF · \(id.prefix(6).uppercased())"
    }
}

enum ShelfProgress: Equatable, Sendable {
    case page(Int)
    case unknown
    case unavailable
}

// 旧版只认识 id 和 title。最近打开顺序与当前书共用一次原子替换，不另存易过期的页码。
private struct LibraryIndex: Codable {
    let id: String
    let title: String
    let recent: [ShelfBook]?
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

    private func decodeIndex(_ data: Data) throws -> LibraryIndex {
        guard let index = try? JSONDecoder().decode(LibraryIndex.self, from: data),
              Self.validBookID(index.id) else { throw LibraryError.damaged }
        return index
    }

    func currentReference() throws -> (id: String, title: String)? {
        guard let data = try AtomicFiles.read(currentURL, in: root) else { return nil }
        let index = try decodeIndex(data)
        return (index.id, index.title)
    }

    func knownTitle(for id: String) throws -> String? {
        guard let data = try AtomicFiles.read(currentURL, in: root), let index = try? decodeIndex(data) else { return nil }
        if index.id == id { return index.title }
        return index.recent?.first { $0.id == id }?.title
    }

    func isCurrent(_ book: Book) throws -> Bool {
        guard try currentReference()?.id == book.id else { return false }
        return try localSource(for: book.id) == book.url
    }

    private func legacyBook(id: String, title: String? = nil) -> ShelfBook {
        let document = (try? localSource(for: id)).flatMap { PDFDocument(url: $0) }
        return ShelfBook(id: id, title: ShelfBook.displayTitle(title, document: document, id: id),
                         pageCount: document?.pageCount)
    }

    private func indexedBooks(_ index: LibraryIndex) -> [ShelfBook] {
        var seen = Set<String>()
        var books = (index.recent ?? []).filter {
            Self.validBookID($0.id) && !$0.title.isEmpty && seen.insert($0.id).inserted
        }
        if books.first?.id != index.id {
            books.removeAll { $0.id == index.id }
            books.insert(legacyBook(id: index.id, title: index.title), at: 0)
        }
        return books
    }

    func makeCurrent(_ book: Book) throws {
        var recent = [ShelfBook(id: book.id, title: book.title, pageCount: book.pageCount)]
        if let data = try AtomicFiles.read(currentURL, in: root) {
            if let index = try? decodeIndex(data) {
                recent += indexedBooks(index).filter { $0.id != book.id }
            } else {
                // 只有在读者成功选择另一本书时才修复损坏的指针，保留原始数据。
                let backup = root.appendingPathComponent("current-\(UUID().uuidString).json")
                try AtomicFiles.write(data, to: backup)
            }
        }
        let index = LibraryIndex(id: book.id, title: book.title, recent: recent)
        let data = try JSONEncoder().encode(index)
        try Task.checkCancellation()
        try writeCurrent(data, currentURL)
    }

    func shelf() throws -> [ShelfBook] {
        try Task.checkCancellation()
        guard try AtomicFiles.checkType(root, .typeDirectory) else { return [] }
        let index = (try? AtomicFiles.read(currentURL, in: root)).flatMap { try? decodeIndex($0) }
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
        return known + older.map(\.0)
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
