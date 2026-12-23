import Foundation
import PencilKit

/// 事务边界为单个文件。检查磁盘、比较版本及替换三步在同一个 actor 调用内完成。
actor ReaderStore {
    typealias Write = @Sendable (Data, URL) throws -> Void
    struct VersionConflict: Error {}
    private struct Pending {
        let revision: UInt64
        let bytes: Data
    }

    private let root: URL
    private let write: Write
    private var pending: [URL: Pending] = [:]
    // 旧书还有失败的快照时，只排队这次结果。重试先恢复快照，再合并仍有效的等待。
    private var pendingReplies: [UUID: ConversationReply] = [:]
    // 版本冲突不能靠重写旧快照恢复。只隔离本次会话的冲突文件，其他文件仍可正常保存。
    private var conflicts: Set<URL> = []
    // 未通过校验或编码的快照没有可重试的字节。直到同一文件收到有效快照，都不能报告已保存或允许删除。
    private var rejected: Set<URL> = []
    var hasPending: Bool { !pending.isEmpty || !pendingReplies.isEmpty || !conflicts.isEmpty || !rejected.isEmpty }

    func hasPending(for bookID: String) throws -> Bool {
        let directory = try AtomicFiles.folder(bookID, root: root).pathComponents
        // 冲突文件已退出自动重试队列，但对应的书仍有未写入的记录或笔迹。
        func belongsToBook(_ url: URL) -> Bool { url.pathComponents.starts(with: directory) }
        return pending.keys.contains(where: belongsToBook) || conflicts.contains(where: belongsToBook)
            || rejected.contains(where: belongsToBook) || pendingReplies.values.contains { $0.request.bookID == bookID }
    }

    func hasPending(for bookIDs: Set<String>) throws -> Bool {
        guard hasPending else { return false }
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

    func loadForOpening(_ bookID: String) throws -> (record: ReaderRecord, highestPageIndex: Int?) {
        let record = try loadRecord(bookID) ?? ReaderRecord()
        // 解码已排除负页码。只需在书库拿到 PDF 实际页数后核对所有来源页的上界。
        var highest = record.position?.pageIndex ?? 0
        for card in record.cards.items {
            highest = max(highest, card.source.page.index)
            for copy in card.attachments { highest = max(highest, copy.page.index) }
        }
        return (record, highest)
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
        try persist(revision: record.revision, at: recordURL(bookID)) {
            try validate(record, for: bookID)
            // 同版本重试按快照字节核对，避免同一条记录因 JSON 字段顺序不同被误判。
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(record)
        }
    }

    /// 只由已经离开的书调用。读最新存档、匹配请求和落盘共用同一个 actor，不以发起时的快照写回。
    func mergeReply(_ reply: ConversationReply) throws {
        let request = reply.request
        let file = try recordURL(request.bookID)
        pendingReplies[request.requestID] = reply
        guard !conflicts.contains(file) else { throw VersionConflict() }
        guard pending[file] == nil, !rejected.contains(file) else { throw LibraryError.unsaved }
        if var latest = try loadRecord(request.bookID), latest.cards.receive(reply) {
            latest.revision += 1
            guard try saveRecord(latest, for: request.bookID) else { throw VersionConflict() }
        }
        pendingReplies[request.requestID] = nil
    }

    // 预览由用户决定重试或取消。一次失败的预览不能留在普通记录的自动重试队列里。
    func commitPreview(_ candidate: ReaderRecord, for bookID: String) throws {
        let file = try recordURL(bookID)
        try validate(candidate, for: bookID)
        guard pending[file] == nil, !conflicts.contains(file), !rejected.contains(file) else { throw LibraryError.damaged }
        if let bytes = try AtomicFiles.read(file, in: root), try decodeRecord(bytes, for: bookID).revision >= candidate.revision {
            throw LibraryError.damaged
        }
        try write(JSONEncoder().encode(candidate), file)
    }

    func saveInk(_ page: InkPage, for key: PageKey) throws -> Bool {
        try persist(revision: page.revision, at: inkURL(key)) {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(page)
            _ = try decodePage(data)
            return data
        }
    }

    private func persist(revision: UInt64, at file: URL, encode: () throws -> Data) throws -> Bool {
        guard !conflicts.contains(file) else { return false }
        let data: Data
        do { data = try encode() }
        catch {
            rejected.insert(file)
            throw error
        }
        if let existing = pending[file] {
            if existing.revision > revision { return false }
            if existing.revision == revision {
                // 相同版本只能重试原数据，不替换还没写成功的快照。
                let same = existing.bytes == data
                if same { rejected.remove(file) } else { rejected.insert(file) }
                return try replacePending(at: file) && same
            }
        }
        rejected.remove(file)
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
                conflicts.insert(file)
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
        for reply in Array(pendingReplies.values) { try mergeReply(reply) }
        if !conflicts.isEmpty { throw VersionConflict() }
    }
}
