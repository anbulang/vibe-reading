import Foundation
import PencilKit

/// 事务边界为单个文件。检查磁盘、比较版本及替换三步在同一个 actor 调用内完成。
actor ReaderStore {
    typealias Write = @Sendable (Data, URL) throws -> Void
    private struct Pending {
        let revision: UInt64
        let bytes: Data
    }

    private let root: URL
    private let write: Write
    private var pending: [URL: Pending] = [:]
    var hasPending: Bool { !pending.isEmpty }

    func hasPending(for bookID: String) throws -> Bool {
        let directory = try AtomicFiles.folder(bookID, root: root)
        return pending.keys.contains { $0.pathComponents.starts(with: directory.pathComponents) }
    }

    func hasPending(for bookIDs: Set<String>) throws -> Bool {
        guard !pending.isEmpty else { return false }
        return try bookIDs.contains { try hasPending(for: $0) }
    }

    init(root: URL, write: @escaping Write = AtomicFiles.write) {
        self.root = root
        self.write = write
    }

    private func inkURL(_ key: PageKey) throws -> URL {
        guard key.index >= 0 else { throw CocoaError(.fileReadInvalidFileName) }
        return try AtomicFiles.folder(key.bookID, root: root).appendingPathComponent("ink")
            .appendingPathComponent("\(key.index).plist")
    }

    private func recordURL(_ id: String) throws -> URL {
        try AtomicFiles.folder(id, root: root).appendingPathComponent("reader.json")
    }

    private func decodePage(_ data: Data) throws -> InkPage {
        let saved = try PropertyListDecoder().decode(InkPage.self, from: data)
        guard saved.version == 1, saved.revision < .max, saved.geometry.valid else { throw LibraryError.damaged }
        _ = try PKDrawing(data: saved.drawingData)
        return saved
    }

    // 在存储队列核对书籍身份与可解码的笔画，不能让非空但损坏的附件随下次自动保存被覆盖。
    private func validate(_ record: ReaderRecord, for bookID: String) throws {
        guard record.isValid else { throw LibraryError.damaged }
        for card in record.cards.items {
            guard card.source.page.bookID == bookID else { throw LibraryError.damaged }
            for copy in card.attachments {
                let drawing = try PKDrawing(data: copy.drawingData)
                guard !drawing.strokes.isEmpty else { throw LibraryError.damaged }
            }
        }
    }

    private func decodeRecord(_ data: Data, for bookID: String) throws -> ReaderRecord {
        let record = try JSONDecoder().decode(ReaderRecord.self, from: data)
        try validate(record, for: bookID)
        return record
    }

    func loadRecord(_ bookID: String) throws -> ReaderRecord? {
        try AtomicFiles.read(recordURL(bookID), in: root).map { try decodeRecord($0, for: bookID) }
    }

    func loadInk(_ key: PageKey) throws -> InkPage? {
        try AtomicFiles.read(inkURL(key), in: root).map(decodePage)
    }

    /// 页画布离屏后会释放。重挂时继续编辑上次失败的快照，不从旧磁盘版本重新编号。
    func inkForEditing(_ key: PageKey) throws -> InkPage? {
        let file = try inkURL(key)
        if let saved = pending[file] { return try decodePage(saved.bytes) }
        return try loadInk(key)
    }

    func saveRecord(_ record: ReaderRecord, for bookID: String) throws -> Bool {
        try validate(record, for: bookID)
        return try persist(JSONEncoder().encode(record), revision: record.revision, at: recordURL(bookID))
    }

    // 预览由用户决定重试或取消。一次失败的预览不能留在普通记录的自动重试队列里。
    func commitPreview(_ candidate: ReaderRecord, for bookID: String) throws {
        let file = try recordURL(bookID)
        try validate(candidate, for: bookID)
        guard pending[file] == nil else { throw LibraryError.damaged }
        if let bytes = try AtomicFiles.read(file, in: root), try decodeRecord(bytes, for: bookID).revision >= candidate.revision {
            throw LibraryError.damaged
        }
        try write(JSONEncoder().encode(candidate), file)
    }

    func saveInk(_ page: InkPage, for key: PageKey) throws -> Bool {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(page)
        _ = try decodePage(data)
        return try persist(data,revision:page.revision,at:inkURL(key))
    }

    private func persist(_ data: Data, revision: UInt64, at file: URL) throws -> Bool {
        if let existing = pending[file] {
            if existing.revision > revision { return false }
            if existing.revision == revision {
                // 相同版本只能重试原数据，不替换还没写成功的快照。
                let written = try replacePending(at: file)
                return written && existing.bytes == data
            }
        }
        pending[file] = Pending(revision: revision, bytes: data)
        return try replacePending(at: file)
    }

    @discardableResult
    private func replacePending(at file: URL) throws -> Bool {
        guard let item = pending[file] else { return false }
        if let bytes = try AtomicFiles.read(file, in: root) {
            let current = try file.pathExtension == "json"
                ? decodeRecord(bytes, for: file.deletingLastPathComponent().lastPathComponent).revision
                : decodePage(bytes).revision
            guard current < item.revision else {
                pending.removeValue(forKey: file)
                return false
            }
        }
        // 只有书库能建立书籍目录。删除回滚受阻时保留待重试的快照，不能抢占原书路径。
        if file.pathExtension == "plist" {
            let ink = file.deletingLastPathComponent()
            if try !AtomicFiles.checkType(ink, .typeDirectory) {
                try FileManager.default.createDirectory(at: ink, withIntermediateDirectories: false)
            }
        }
        try write(item.bytes, file)
        pending.removeValue(forKey: file)
        return true
    }

    func retryPending() throws {
        for file in Array(pending.keys) { try replacePending(at: file) }
    }
}
