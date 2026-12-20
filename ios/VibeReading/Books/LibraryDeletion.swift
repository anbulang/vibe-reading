import Darwin
import Foundation

struct BookDeletion: Sendable {
    let books: [ShelfBook]
    let cleanupPending: Bool
}

extension BookLibrary {
    private var removalRoot: URL { root.appendingPathComponent(".deleting", isDirectory: true) }

    func delete(_ confirmed: ShelfBook,
                purge: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) throws -> BookDeletion {
        try delete([confirmed], purge: purge)
    }

    /// 整批只提交一次书单。核对、暂移和提交都在同一个 actor 调用内完成。
    func delete(_ confirmed: [ShelfBook],
                purge: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) throws -> BookDeletion {
        try Task.checkCancellation()
        guard try recoverDeletion(purge: purge) else { throw LibraryEditError.previousCleanupPending }
        let state = try shelfAfterRemoving(confirmed)
        var folders: [URL] = []
        for item in confirmed {
            try Task.checkCancellation()
            let directory = try checkedFolder(for: item.id)
            // 书目可以缺副本或目录，但不能通过链接移走书库外的文件。
            guard try AtomicFiles.checkType(directory, .typeDirectory) else { continue }
            try verifySource(of: item, in: directory)
            try AtomicFiles.checkType(directory.appendingPathComponent("chapters.json"), .typeRegular)
            folders.append(directory)
        }

        let fm = FileManager.default
        let token = UUID()
        let batch = removalRoot.appendingPathComponent("\(token.uuidString).batch", isDirectory: true)
        if !folders.isEmpty {
            try fm.createDirectory(at: removalRoot, withIntermediateDirectories: true)
            try fm.createDirectory(at: batch, withIntermediateDirectories: false)
        }
        do {
            for directory in folders {
                try Task.checkCancellation()
                try fm.moveItem(at: directory, to: batch.appendingPathComponent(directory.lastPathComponent))
            }
            try saveShelf(state.books, currentID: state.currentID, removal: folders.isEmpty ? nil : token)
        } catch {
            if !folders.isEmpty {
                do { try restoreBatch(batch) }
                catch { throw LibraryEditError.recoveryFailed }
            }
            throw error
        }

        for item in confirmed { covers.removeObject(forKey: item.id as NSString) }
        if !folders.isEmpty {
            do { try purge(try markCommitted(batch, token: token)) }
            catch { return BookDeletion(books: state.books, cleanupPending: true) }
        }
        return BookDeletion(books: state.books, cleanupPending: false)
    }

    /// 缺失的副本允许清理残留记录。若副本已被替换，先确认没有混入其他书的文件。
    private func verifySource(of item: ShelfBook, in directory: URL) throws {
        let file = directory.appendingPathComponent("source.pdf")
        guard try AtomicFiles.checkType(file, .typeRegular) else { return }
        guard let version = LibrarySourceVersion(file) else { throw LibraryError.damaged }
        if version == item.sourceVersion { return }
        guard let handle = version.open(file) else { throw LibraryError.damaged }
        defer { try? handle.close() }
        guard try Self.digest(handle) == item.id, LibrarySourceVersion(file) == version else {
            throw LibraryEditError.mismatchedSource(item.title)
        }
    }

    /// 清理前先标记整批已提交。即使稍后书单损坏，也不会把清理了一半的文件恢复到书库。
    private func markCommitted(_ stage: URL, token: UUID) throws -> URL {
        if stage.pathExtension == "committed" { return stage }
        let final = removalRoot.appendingPathComponent("\(token.uuidString).committed", isDirectory: true)
        try FileManager.default.moveItem(at: stage, to: final)
        return final
    }

    /// 暂存目录里只有本次已经移走的书。某一本被占位时，仍先还原其他书，冲突留待重试。
    private func restoreBatch(_ batch: URL) throws {
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil)
        for entry in entries {
            let id = entry.lastPathComponent
            guard Self.validBookID(id), fileType(entry) == .typeDirectory else { continue }
            let original = root.appendingPathComponent(id, isDirectory: true)
            do {
                guard try !AtomicFiles.checkType(original, .typeDirectory) else { continue }
                try fm.moveItem(at: entry, to: original)
            } catch { continue }
        }
        // 只移除空目录。任何未能还原或无法识别的条目都留在原处。
        guard Darwin.rmdir(batch.path) == 0 else { throw LibraryEditError.recoveryFailed }
    }

    /// 中断时以原子写入的操作标识为准。书单中不留已删书的名称或内容标识。
    @discardableResult
    func recoverDeletion(purge: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) throws -> Bool {
        guard try AtomicFiles.checkType(root, .typeDirectory),
              try AtomicFiles.checkType(removalRoot, .typeDirectory) else { return true }
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(at: removalRoot, includingPropertiesForKeys: nil)
        guard !entries.isEmpty else { return true }
        let committed = try lastRemovalToken()
        var finished = true
        for staged in entries {
            let parts = staged.lastPathComponent.components(separatedBy: ".")
            guard parts.count == 2, let token = UUID(uuidString: parts[0]),
                  parts[1] == "committed" || parts[1] == "batch" || Self.validBookID(parts[1]),
                  try AtomicFiles.checkType(staged, .typeDirectory) else { continue }
            if parts[1] == "committed" || token == committed {
                do { try purge(try markCommitted(staged, token: token)) }
                catch { finished = false }
            } else if parts[1] == "batch" {
                try restoreBatch(staged)
            } else {
                // 旧版单册暂存目录使用「操作标识.书籍标识」。
                let original = root.appendingPathComponent(parts[1], isDirectory: true)
                guard !fm.fileExists(atPath: original.path) else { throw LibraryEditError.recoveryFailed }
                try fm.moveItem(at: staged, to: original)
            }
        }
        return finished
    }
}
