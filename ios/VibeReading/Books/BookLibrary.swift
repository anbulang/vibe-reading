import CryptoKit
import Darwin
import PDFKit

enum BookChoice: Sendable {
    case file(URL)
    case shelf(String)
}

// 异步读取完成后再核实 PDF 副本和实际页数，核对至更新当前书之间不再跨队列等待。
struct BookRecord<Value: Sendable>: Sendable {
    typealias Loader = @Sendable (String) async throws -> (record: Value, highestPageIndex: Int?)
    private let saved: (record: Value, highestPageIndex: Int?)?

    init(for id: String, load: Loader) async throws {
        do { saved = try await load(id) }
        catch is CancellationError { throw CancellationError() }
        catch { saved = nil }
        try Task.checkCancellation()
    }

    func checked(for book: Book, allowReadOnly: Bool) throws -> Value? {
        guard let saved, (0..<book.pageCount).contains(saved.highestPageIndex ?? 0) else {
            guard allowReadOnly else { throw LibraryError.damagedRecord }
            return nil
        }
        return saved.record
    }
}

struct Book: Sendable, Identifiable {
    let id: String
    let url: URL
    var title: String
    // 改名前可直接从显示名计算。仅旧版已改名或摘要损坏的记录无法还原。
    private(set) var originalTitleDigest: Data?
    let automaticChapters: [Chapter]
    let pageCount: Int
    var chapters: [Chapter]
    var chapterRevision: UUID?
    var chapterLoadFailed = false

    init(id: String, url: URL, title: String, chapters: [Chapter], pageCount: Int) {
        self.id = id
        self.url = url
        self.title = title
        self.originalTitleDigest = PDFText.titleDigest(title, bookID: id)
        self.automaticChapters = chapters
        self.chapters = chapters
        self.pageCount = pageCount
    }

    mutating func applyRename(_ item: ShelfBook) {
        guard item.id == id, item.customTitle == true else { return }
        title = item.title
        originalTitleDigest = item.originalTitleDigest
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
    case unreadable, protected, damaged, damagedRecord, busy, unsaved
    static let repairHint = "请在书库点「导入」→「打开一本」，重新选择原件。"

    var errorDescription: String? {
        switch self {
        case .unreadable: "未能打开这份 PDF，请检查文件是否完整。"
        case .protected: "这份 PDF 已加密或限制复制，请选择其他文件。"
        case .damaged: "本地副本无法读取。" + Self.repairHint
        case .damagedRecord: "这本书的阅读记录暂时无法恢复。只读打开可查看原文，已有批注和手写记录会保留。"
        case .busy: "请先完成当前操作，再试一次。"
        case .unsaved: "这本书还有未保存的内容，请先在书库或阅读页重试保存。"
        }
    }

    static func openingMessage(_ error: Error) -> String {
        if let reason = error as? LibraryError { return reason.localizedDescription }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
            return "可用空间不足，请腾出空间后再试。"
        }
        return "暂时无法打开这本书，请检查本地文件和可用空间。"
    }
}

actor BookLibrary {
    static let defaultRoot = URL.applicationSupportDirectory.appending(path: "Books", directoryHint: .isDirectory)
    private let fm = FileManager.default
    let root: URL
    typealias Write = @Sendable (Data, URL) throws -> Void
    var organizationSessions: [String: UUID] = [:]
    // 旧目录草稿撤销至空白后，只有原编辑器能在本次打开期间重做。
    var emptiedOutputDrafts: [OutputScope: (revision: UUID, id: UUID, parent: UUID?)] = [:]
    let writeOrganization: Write
    let writeOutput: Write
    let writeChapters: Write
    let writeCurrent: Write
    let covers = NSCache<NSString, CachedLibraryCover>()
    typealias RenderCover = @Sendable (URL, String?, LibrarySourceVersion) async -> LibraryCover
    let renderCover: RenderCover

    init(root: URL = defaultRoot, writeCurrent: @escaping Write = AtomicFiles.write,
         writeOrganization: @escaping Write = AtomicFiles.write,
         writeOutput: @escaping Write = AtomicFiles.write,
         writeChapters: @escaping Write = AtomicFiles.write, renderCover: RenderCover? = nil) {
        self.root = root
        self.writeCurrent = writeCurrent
        self.writeOrganization = writeOrganization
        self.writeOutput = writeOutput
        self.writeChapters = writeChapters
        let renderer = LibraryCoverRenderer()
        self.renderCover = renderCover ?? { file, id, version in
            await renderer.render(file, verifying: id, version: version)
        }
        covers.totalCostLimit = 24 * 1024 * 1024
        covers.countLimit = 64
    }

    func importPDF(from url: URL) async throws -> Book {
        try await open(.file(url)) { _ in ((), nil) }.book
    }

    func open(id: String) async throws -> Book {
        try await open(.shelf(id)) { _ in ((), nil) }.book
    }

    /// 先核对 PDF 的实际页数和目标记录。确认可切换之后，才安装副本并原子更新最近阅读。
    func open<Record: Sendable>(_ choice: BookChoice, allowReadOnly: Bool = false,
                                loadRecord: BookRecord<Record>.Loader) async throws -> (book: Book, record: Record?) {
        try Task.checkCancellation()
        try recoverDeletion()
        switch choice {
        case .shelf(let id):
            _ = try localSource(for: id)
            let saved = try await BookRecord(for: id, load: loadRecord)
            let book = try existingBook(id: id, title: knownTitle(for: id) ?? "")
            let record = try saved.checked(for: book, allowReadOnly: allowReadOnly)
            return (try makeCurrent(book), record)
        case .file(let url):
            let temp = root.appendingPathComponent(UUID().uuidString + ".pdf")
            defer { try? fm.removeItem(at: temp) }
            let book = try stageImport(from: url, at: temp)
            let saved = try await BookRecord(for: book.id, load: loadRecord)
            let record = try saved.checked(for: book, allowReadOnly: allowReadOnly)
            let current = try withCopyInstallation(from: temp, for: book.id, allowRepair: true) { install in
                try makeCurrent(book, install: install)
            }
            return (current, record)
        }
    }

    func prepareLibraryRoot() throws {
        var directory = root
        try AtomicFiles.checkType(directory, .typeDirectory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
    }

    func stagePDF(from url: URL, at temp: URL) throws -> String {
        try prepareLibraryRoot()
        try copyCoordinated(url, to: temp)
        guard try AtomicFiles.checkType(temp, .typeRegular) else { throw LibraryError.unreadable }
        return try Self.digest(temp)
    }

    private func stageImport(from url: URL, at temp: URL) throws -> Book {
        let id = try stagePDF(from: url, at: temp)
        let title = url.deletingPathExtension().lastPathComponent
        let folder = try checkedFolder(for: id)
        let destination = folder.appendingPathComponent("source.pdf")
        try AtomicFiles.checkType(destination, .typeRegular)
        return try inspect(temp, path: destination, id: id, title: title)
    }

    /// 提交方先读旧书目，再调用 install 安装副本。只有直接打开原件才允许修复已有副本。
    func withCopyInstallation<Result>(from temp: URL, for id: String, allowRepair: Bool,
                                      commit: (_ install: () throws -> Date?) throws -> Result) throws -> Result {
        try Task.checkCancellation()
        let folder = try checkedFolder(for: id)
        let destination = folder.appendingPathComponent("source.pdf")
        var createdFolder = false
        var installed = false
        do {
            return try commit {
                if try !AtomicFiles.checkType(folder, .typeDirectory) {
                    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                    createdFolder = true
                }
                if try !AtomicFiles.checkType(destination, .typeRegular) {
                    try fm.moveItem(at: temp, to: destination)
                    installed = true
                    return .now
                }
                guard allowRepair else { throw LibraryError.damaged }
                if try Self.digest(destination) != id {
                    _ = try fm.replaceItemAt(destination, withItemAt: temp)
                }
                return nil
            }
        } catch {
            // 只撤回这次放入的副本。rmdir 只会移除空目录，保留已有目录和任何新写入的记录。
            if installed { try? fm.removeItem(at: destination) }
            if createdFolder { _ = Darwin.rmdir(folder.path) }
            throw error
        }
    }

    func current() async throws -> Book? {
        try recoverDeletion()
        guard let ref = try currentReference() else { return nil }
        var book = try existingBook(id: ref.id, title: ref.title)
        if let item = ref.item { book.applyRename(item) }
        return book
    }

    /// 材料预览只读取目标书，不更新续读标识或最近阅读顺序。
    func organizationBook(id: String, origin: OrganizationArchive.Origin) throws -> Book {
        let latest = try organizationArchive(for: id)
        // 损坏目录每读一次都会换会话。只允许同一导入、同一原件继续只读回看。
        let damagedPreview = origin.chapterLoadFailed && latest.isReadOnly
            && origin.entryID == latest.origin.entryID && origin.source == latest.origin.source
            && origin.chapterRevision == latest.origin.chapterRevision
        guard origin.matchesSource(latest.origin) || damagedPreview,
              let item = try shelf().first(where: { $0.id == id }) else { throw OrganizationStoreError.outdated }
        var book = try existingBook(id: id, title: item.title)
        book.applyRename(item)
        return book
    }

    private func existingBook(id: String, title: String) throws -> Book {
        let file = try localSource(for: id)
        guard try Self.digest(file) == id else { throw LibraryError.damaged }
        return try inspect(file, path: file, id: id, title: title)
    }

    func validatedPDF(_ file: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: file) else { throw LibraryError.unreadable }
        guard !doc.isEncrypted, !doc.isLocked, doc.allowsCopying else { throw LibraryError.protected }
        guard doc.pageCount > 0, doc.page(at: 0) != nil else { throw LibraryError.unreadable }
        return doc
    }

    private func inspect(_ file: URL, path: URL, id: String, title: String) throws -> Book {
        let doc = try validatedPDF(file)
        let book = Book(id: id, url: path, title: ShelfBook.displayTitle(title, document: doc, id: id),
                        chapters: ChapterIndex.chapters(in: doc), pageCount: doc.pageCount)
        return restoringChapters(in: book)
    }

    static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try digest(file)
    }

    static func digest(_ file: FileHandle) throws -> String {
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
