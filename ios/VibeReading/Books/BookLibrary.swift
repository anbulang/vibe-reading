import CryptoKit
import PDFKit

struct Book: Sendable, Identifiable {
    let id: String
    let url: URL
    let title: String
    let automaticChapters: [Chapter]
    let pageCount: Int
    var chapters: [Chapter]
    var chapterRevision: UUID?
    var chapterLoadFailed = false

    init(id: String, url: URL, title: String, chapters: [Chapter], pageCount: Int) {
        self.id = id
        self.url = url
        self.title = title
        self.automaticChapters = chapters
        self.chapters = chapters
        self.pageCount = pageCount
    }

    /// 自动目录和经过校验的修订都按页连续排列。阅读、选文和手写选卡共用这个边界。
    func chapter(containing pageIndex: Int) -> Chapter? {
        guard pageIndex >= 0, pageIndex < pageCount else { return nil }
        var lower = 0, upper = chapters.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if chapters[middle].pages.upperBound <= pageIndex { lower = middle + 1 }
            else { upper = middle }
        }
        return lower < chapters.count ? chapters[lower] : nil
    }

    /// 同时看见两页时，侧栏跟随目标卡所在章。尽量沿用当前页或实际落笔页，不滚动 PDF。
    func pageForCardList(current: Int, source: Int, interaction: Int? = nil) -> Int {
        guard let target = chapter(containing: source), !target.pages.contains(current) else { return current }
        if let interaction, target.pages.contains(interaction) { return interaction }
        return source
    }
}

enum LibraryError: LocalizedError {
    case unreadable, protected, damaged
    var errorDescription: String? {
        switch self {
        case .unreadable: "未能打开这份 PDF，请检查文件是否完整。"
        case .protected: "这份 PDF 已加密或限制复制，请选择其他文件。"
        case .damaged: "本地副本无法读取，请重新选择原文件。"
        }
    }
}

actor BookLibrary {
    static let defaultRoot = URL.applicationSupportDirectory.appending(path: "Books", directoryHint: .isDirectory)
    private struct Current: Codable {
        let id: String
        let title: String
    }
    private let fm = FileManager.default
    let root: URL
    let writeChapters: @Sendable (Data, URL) throws -> Void
    init(root: URL = defaultRoot, writeChapters: @escaping @Sendable (Data, URL) throws -> Void = AtomicFiles.write) {
        self.root = root
        self.writeChapters = writeChapters
    }
    private var currentURL: URL { root.appendingPathComponent("current.json") }

    func importPDF(from url: URL) async throws -> Book {
        try Task.checkCancellation()
        var directory = root
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)

        let temp = root.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? fm.removeItem(at: temp) }
        try copyCoordinated(url, to: temp)
        let id = try digest(temp)
        let current = Current(id: id, title: url.deletingPathExtension().lastPathComponent)
        let folder = root.appendingPathComponent(id)
        let destination = folder.appendingPathComponent("source.pdf")
        let book = try inspect(temp, path: destination, reference: current)
        try Task.checkCancellation()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) {
            if try digest(destination) != id {
                _ = try fm.replaceItemAt(destination, withItemAt: temp)
            }
        } else {
            try fm.moveItem(at: temp, to: destination)
        }
        try Task.checkCancellation()
        try JSONEncoder().encode(current).write(to: currentURL, options: .atomic)
        return book
    }

    private func currentReference() throws -> Current? {
        guard let data = try AtomicFiles.read(currentURL) else { return nil }
        let ref = try JSONDecoder().decode(Current.self, from: data)
        guard ref.id.count == 64, ref.id.allSatisfy(\.isHexDigit) else { throw LibraryError.damaged }
        return ref
    }

    func isCurrent(_ book: Book) throws -> Bool {
        guard try currentReference()?.id == book.id else { return false }
        let file = root.appendingPathComponent(book.id).appendingPathComponent("source.pdf")
        return book.url == file && fm.fileExists(atPath: file.path)
    }

    func current() async throws -> Book? {
        guard let ref = try currentReference() else { return nil }
        let file = root.appendingPathComponent(ref.id).appendingPathComponent("source.pdf")
        guard try digest(file) == ref.id else { throw LibraryError.damaged }
        return try inspect(file, path: file, reference: ref)
    }

    private func inspect(_ file: URL, path: URL, reference: Current) throws -> Book {
        guard let doc = PDFDocument(url: file) else { throw LibraryError.unreadable }
        guard !doc.isEncrypted, !doc.isLocked, doc.allowsCopying else { throw LibraryError.protected }
        guard doc.pageCount > 0, doc.page(at: 0) != nil else { throw LibraryError.unreadable }
        let book = Book(id: reference.id, url: path, title: reference.title,
                        chapters: ChapterIndex.chapters(in: doc), pageCount: doc.pageCount)
        return restoringChapters(in: book)
    }

    private func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func copyCoordinated(_ url: URL, to target: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { local in
            do {
                guard try local.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw LibraryError.unreadable
                }
                try FileManager.default.copyItem(at: local, to: target)
            } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
    }
}
