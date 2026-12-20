import Foundation

struct BookDeletion: Sendable {
    let books: [ShelfBook]
    let cleanupPending: Bool
}

extension BookLibrary {
    private var removalRoot: URL { root.appendingPathComponent(".deleting", isDirectory: true) }

    /// 目录暂移和书单提交都在同一个 actor 调用中完成。此处不等待其他任务。
    func delete(_ confirmed: ShelfBook,
                purge: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) throws -> BookDeletion {
        try Task.checkCancellation()
        guard try recoverDeletion(purge: purge) else { throw LibraryEditError.previousCleanupPending }
        var state = try editableShelf(for: confirmed)
        state.books.remove(at: state.offset)
        let directory = try checkedFolder(for: confirmed.id)
        let fm = FileManager.default
        // 副本缺失的旧条目也能清理。只使用库内按标识构造的路径，不接受书名或来源 URL。
        guard try AtomicFiles.checkType(directory, .typeDirectory) else {
            try saveShelf(state.books, currentID: state.currentID)
            covers.removeObject(forKey: confirmed.id as NSString)
            return BookDeletion(books: state.books, cleanupPending: false)
        }
        try AtomicFiles.checkType(directory.appendingPathComponent("source.pdf"), .typeRegular)
        try AtomicFiles.checkType(directory.appendingPathComponent("chapters.json"), .typeRegular)
        let token = UUID()
        try fm.createDirectory(at: removalRoot, withIntermediateDirectories: true)
        let staged = removalRoot.appendingPathComponent("\(token.uuidString).\(confirmed.id)", isDirectory: true)
        try fm.moveItem(at: directory, to: staged)
        do {
            try saveShelf(state.books, currentID: state.currentID, removal: token)
        } catch {
            do { try fm.moveItem(at: staged, to: directory) }
            catch { throw LibraryEditError.recoveryFailed }
            throw error
        }
        covers.removeObject(forKey: confirmed.id as NSString)
        do { try purge(try markCommitted(staged, token: token)) }
        catch { return BookDeletion(books: state.books, cleanupPending: true) }
        return BookDeletion(books: state.books, cleanupPending: false)
    }

    /// 先去掉原书标识再清理。即使稍后书单损坏，也不会把清理了一半的文件恢复到书库。
    private func markCommitted(_ stage: URL, token: UUID) throws -> URL {
        if stage.pathExtension == "committed" { return stage }
        let final = removalRoot.appendingPathComponent("\(token.uuidString).committed", isDirectory: true)
        try FileManager.default.moveItem(at: stage, to: final)
        return final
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
                  parts[1] == "committed" || Self.validBookID(parts[1]),
                  try AtomicFiles.checkType(staged, .typeDirectory) else { continue }
            if parts[1] == "committed" || token == committed {
                do { try purge(try markCommitted(staged, token: token)) }
                catch { finished = false }
            } else {
                let original = root.appendingPathComponent(parts[1], isDirectory: true)
                guard !fm.fileExists(atPath: original.path) else { throw LibraryEditError.recoveryFailed }
                try fm.moveItem(at: staged, to: original)
            }
        }
        return finished
    }
}
