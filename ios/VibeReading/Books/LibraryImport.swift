import PDFKit

/// 同一份文件可以直接阅读，也可以只加入书库。用途由打开选择器前的操作决定。
enum LibraryPDFAction {
    case open, batch

    enum Selection: Equatable {
        case open(URL)
        case batch([URL])
    }

    var allowsMultipleSelection: Bool { self == .batch }

    func selection(_ files: [URL]) -> Selection? {
        guard let first = files.first else { return nil }
        switch self {
        case .open: return files.count == 1 ? .open(first) : nil
        case .batch: return .batch(files)
        }
    }
}

struct LibraryImportProgress: Sendable {
    let completed: Int
    let total: Int
    let fileName: String
}

struct LibraryImportEntry: Identifiable, Equatable, Sendable {
    enum Duplicate: Sendable { case inLibrary, inBatch, unavailable }
    enum Failure: Sendable { case unreadable, protected, outOfSpace, library }
    enum Outcome: Equatable, Sendable {
        case imported(ShelfBook)
        case skipped(ShelfBook, Duplicate)
        case failed(Failure)
        case unprocessed
    }

    let id: Int
    let fileName: String
    let outcome: Outcome
}

struct LibraryImportReport: Sendable {
    let entries: [LibraryImportEntry]
    let catalog: LibraryCatalog?
    private(set) var imported = [LibraryImportEntry]()
    private(set) var skipped = [LibraryImportEntry]()
    private(set) var failed = [LibraryImportEntry]()
    private(set) var unprocessed = [LibraryImportEntry]()
    private(set) var importedIDs = Set<String>()

    fileprivate init(files: [URL], outcomes: [LibraryImportEntry.Outcome], catalog: LibraryCatalog? = nil) {
        self.catalog = catalog
        entries = files.enumerated().map { offset, file in
            LibraryImportEntry(id: offset, fileName: file.lastPathComponent,
                               outcome: offset < outcomes.count ? outcomes[offset] : .unprocessed)
        }
        for entry in entries {
            switch entry.outcome {
            case .imported(let book):
                imported.append(entry)
                importedIDs.insert(book.id)
            case .skipped: skipped.append(entry)
            case .failed: failed.append(entry)
            case .unprocessed: unprocessed.append(entry)
            }
        }
    }

    var summary: String {
        let counts = "导入 \(imported.count) 本 · 跳过 \(skipped.count) 份 · 失败 \(failed.count) 份"
        let remaining = unprocessed.count
        return remaining == 0 ? counts : counts + " · 未处理 \(remaining) 份"
    }

    func detail(for entry: LibraryImportEntry) -> String {
        func name(_ book: ShelfBook) -> String {
            "《\(book.title)》" + (catalog?.codes[book.id].map { " · \($0)" } ?? "")
        }
        switch entry.outcome {
        case .imported(let book):
            return name(book) + (book.pageCount.map { " · \($0) 页" } ?? "")
        case .skipped(let book, .inLibrary):
            return "书库已有" + name(book)
        case .skipped(let book, .inBatch):
            return "与本次导入的\(name(book))重复"
        case .skipped(let book, .unavailable):
            return "书库已有\(name(book))，副本不可用。" + LibraryError.repairHint
        case .failed(.protected):
            return "PDF 已加密或限制复制。"
        case .failed(.unreadable):
            return "无法读取 PDF，请检查文件是否完整且可访问。"
        case .failed(.outOfSpace):
            return "本机空间不足，请腾出空间后重试。"
        case .failed(.library):
            return "书库暂时无法保存这本书，请检查本机文件后重试。"
        case .unprocessed:
            return "已停止导入，可重新选择此文件。"
        }
    }
}

extension BookLibrary {
    /// 书库导入只追加新书。一次核对书单，逐份提交，整批期间不让换书或删书插入。
    func importPDFs(_ files: [URL], progress: @Sendable (LibraryImportProgress) -> Void = { _ in }) -> LibraryImportReport {
        guard !files.isEmpty, !Task.isCancelled else {
            return LibraryImportReport(files: files, outcomes: [])
        }
        let catalog: LibraryCatalog
        let currentID: String?
        do {
            catalog = try self.catalog()
            // 旧书扫描也能在书单损坏时返回结果，不能据此覆盖不可读的续读指针。
            currentID = try currentReference()?.id
        } catch {
            let count = Task.isCancelled ? 0 : files.count
            return LibraryImportReport(files: files, outcomes: Array(repeating: .failed(.library), count: count))
        }
        var books = catalog.books
        var known = Dictionary(uniqueKeysWithValues: books.enumerated().map { index, book in (book.id, index) })
        var outcomes = [LibraryImportEntry.Outcome]()
        for (index, file) in files.enumerated() {
            if Task.isCancelled { break }
            progress(LibraryImportProgress(completed: index, total: files.count, fileName: file.lastPathComponent))
            let outcome: LibraryImportEntry.Outcome
            do {
                try Task.checkCancellation()
                outcome = try autoreleasepool {
                    try importFile(file, books: books, known: known, previousCount: catalog.books.count,
                                   groups: catalog.groups, currentID: currentID)
                }
                if case .imported(let book) = outcome {
                    known[book.id] = books.count
                    books.append(book)
                }
            } catch is CancellationError {
                break
            } catch LibraryError.protected {
                outcome = .failed(.protected)
            } catch LibraryError.unreadable {
                outcome = .failed(.unreadable)
            } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
                outcome = .failed(.outOfSpace)
            } catch let error as CocoaError where [.fileReadNoSuchFile, .fileNoSuchFile, .fileReadNoPermission,
                                                  .fileReadUnknown].contains(error.code) {
                outcome = .failed(.unreadable)
            } catch {
                outcome = .failed(.library)
            }
            outcomes.append(outcome)
        }
        let updated = books.count == catalog.books.count ? catalog : LibraryCatalog(books: books, groups: catalog.groups)
        return LibraryImportReport(files: files, outcomes: outcomes, catalog: updated)
    }

    private func importFile(_ file: URL, books: [ShelfBook], known: [String: Int], previousCount: Int,
                            groups: [LibraryGroup], currentID: String?) throws -> LibraryImportEntry.Outcome {
        let temp = root.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: temp) }
        let id = try stagePDF(from: file, at: temp)
        let directory = try checkedFolder(for: id)
        if let offset = known[id] {
            let book = books[offset]
            if offset >= previousCount { return .skipped(book, .inBatch) }
            let available = try? verifySource(of: book, in: directory)
            try Task.checkCancellation()
            return .skipped(book, available == true ? .inLibrary : .unavailable)
        }

        // 只需书名和页数。目录、阅读记录及笔迹留到真正打开时加载。
        let document = try validatedPDF(temp)
        let title = ShelfBook.displayTitle(file.deletingPathExtension().lastPathComponent, document: document, id: id)
        let source = directory.appendingPathComponent("source.pdf")
        return try withCopyInstallation(from: temp, for: id, allowRepair: false) { install in
            let importedAt = try install()
            let item = ShelfBook(id: id, title: title, pageCount: document.pageCount, entryID: UUID(),
                                 sourceVersion: LibrarySourceVersion(source), importedAt: importedAt, isUnopened: true)
            try saveShelf(books + [item], currentID: currentID, groups: groups)
            return .imported(item)
        }
    }
}
