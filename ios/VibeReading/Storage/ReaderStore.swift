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

    private func decodeRecord(_ data: Data) throws -> ReaderRecord {
        let record = try JSONDecoder().decode(ReaderRecord.self, from: data)
        guard record.isValid else { throw LibraryError.damaged }
        return record
    }

    func loadRecord(_ bookID: String) throws -> ReaderRecord? {
        try AtomicFiles.read(recordURL(bookID)).map(decodeRecord)
    }

    func loadInk(_ key: PageKey) throws -> InkPage? {
        try AtomicFiles.read(inkURL(key)).map(decodePage)
    }

    func saveRecord(_ record: ReaderRecord, for bookID: String) throws -> Bool {
        guard record.isValid else { throw LibraryError.damaged }
        return try persist(JSONEncoder().encode(record), revision: record.revision, at: recordURL(bookID))
    }

    // 预览由用户决定重试或取消。一次失败的预览不能留在普通记录的自动重试队列里。
    func commitPreview(_ candidate: ReaderRecord, for bookID: String) throws {
        let file = try recordURL(bookID)
        guard candidate.isValid, pending[file] == nil else { throw LibraryError.damaged }
        if let bytes = try AtomicFiles.read(file), try decodeRecord(bytes).revision >= candidate.revision {
            throw LibraryError.damaged
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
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
        if let existing = pending[file], existing.revision > revision { return false }
        pending[file] = Pending(revision: revision, bytes: data)
        return try replacePending(at: file)
    }

    @discardableResult
    private func replacePending(at file: URL) throws -> Bool {
        guard let item = pending[file] else { return false }
        if let bytes = try AtomicFiles.read(file) {
            let current = try file.pathExtension == "json" ? decodeRecord(bytes).revision : decodePage(bytes).revision
            guard current < item.revision else {
                pending.removeValue(forKey: file)
                return false
            }
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(item.bytes, file)
        pending.removeValue(forKey: file)
        return true
    }

    func retryPending() throws {
        for file in Array(pending.keys) { try replacePending(at: file) }
    }
}
