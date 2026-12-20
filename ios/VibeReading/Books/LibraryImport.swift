import PDFKit

struct LibraryImportEntry: Identifiable, Equatable, Sendable {
    enum Duplicate: Sendable { case inLibrary, inBatch, unavailable }
    enum Failure: Sendable { case unreadable, protected, outOfSpace, library }
    enum Outcome: Equatable, Sendable {
        case imported(ShelfBook)
        case skipped(ShelfBook, Duplicate)
        case failed(Failure)
    }

    let id: Int
    let fileName: String
    let outcome: Outcome
}

struct LibraryImportReport: Sendable {
    let entries: [LibraryImportEntry]
}

extension BookLibrary {
    /// 书库导入只追加新书。一次核对书单，逐份提交，整批期间不让换书或删书插入。
    func importPDFs(_ files: [URL]) -> LibraryImportReport {
        guard !files.isEmpty else { return LibraryImportReport(entries: []) }
        let catalog: LibraryCatalog
        let currentID: String?
        do {
            catalog = try self.catalog()
            // 旧书扫描也能在书单损坏时返回结果，不能据此覆盖不可读的续读指针。
            currentID = try currentReference()?.id
        } catch {
            return LibraryImportReport(entries: files.enumerated().map {
                LibraryImportEntry(id: $0.offset, fileName: $0.element.lastPathComponent, outcome: .failed(.library))
            })
        }
        var books = catalog.books
        var known = Dictionary(uniqueKeysWithValues: books.enumerated().map { ($1.id, $0) })
        var entries = [LibraryImportEntry]()
        for (index, file) in files.enumerated() {
            let outcome: LibraryImportEntry.Outcome
            do {
                outcome = try autoreleasepool {
                    try importFile(file, books: books, known: known, previousCount: catalog.books.count,
                                   groups: catalog.groups, currentID: currentID)
                }
                if case .imported(let book) = outcome {
                    known[book.id] = books.count
                    books.append(book)
                }
            } catch LibraryError.protected {
                outcome = .failed(.protected)
            } catch LibraryError.unreadable {
                outcome = .failed(.unreadable)
            } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
                outcome = .failed(.outOfSpace)
            } catch {
                outcome = .failed(.library)
            }
            entries.append(LibraryImportEntry(id: index, fileName: file.lastPathComponent, outcome: outcome))
        }
        return LibraryImportReport(entries: entries)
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
            return .skipped(book, available == true ? .inLibrary : .unavailable)
        }

        // 只需书名和页数。目录、阅读记录及笔迹留到真正打开时加载。
        let document = try validatedPDF(temp)
        let title = ShelfBook.displayTitle(file.deletingPathExtension().lastPathComponent, document: document, id: id)
        let source = directory.appendingPathComponent("source.pdf")
        return try withCopyInstallation(from: temp, for: id, allowRepair: false) { install in
            let importedAt = try install()
            let item = ShelfBook(id: id, title: title, pageCount: document.pageCount, entryID: UUID(),
                                 sourceVersion: LibrarySourceVersion(source), importedAt: importedAt)
            try saveShelf(books + [item], currentID: currentID, groups: groups)
            return .imported(item)
        }
    }
}
