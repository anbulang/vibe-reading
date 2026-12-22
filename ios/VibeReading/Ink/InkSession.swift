import PencilKit
import Foundation

struct PageKey: Codable, Hashable, Sendable {
    let bookID: String
    let index: Int
}

struct InkPage: Codable, Sendable {
    var version = 1
    let revision: UInt64
    let geometry: PageGeometry
    let drawingData: Data
}

/// 一个工作队列只保留每页最新的不可变绘图快照。重新挂载时先等它落盘。
@MainActor
final class InkSession {
    private struct Edit {
        let revision: UInt64
        let geometry: PageGeometry
        let drawing: PKDrawing
    }
    private var tokens: [PageKey: UUID] = [:]
    private var pages: [PageKey: InkPage] = [:]
    private var pending: [PageKey: Edit] = [:]
    private var unfinished = Set<UUID>()
    private var removingBooks = Set<String>()
    private var workers: [PageKey: Task<Void, Never>] = [:]
    private let store: ReaderStore?
    var writeProgress: ((Bool) -> Void)?
    struct WriteResult {
        let key: PageKey
        let hasInk: Bool
        let success: Bool
    }
    var writeResult: ((WriteResult) -> Void)?

    init(store: ReaderStore? = nil) { self.store = store }

    func beginRemoval(of bookID: String, closingReader: Bool) throws {
        try beginRemoval(of: [bookID], closingReader: closingReader)
    }

    /// 删除当前书会释放整个阅读器，须等前一本书的末笔。普通换书仍允许末笔写回原页。
    func beginRemoval(of bookIDs: Set<String>, closingReader: Bool) throws {
        guard !bookIDs.isEmpty else { throw LibraryEditError.stale }
        func affected(_ key: PageKey) -> Bool { closingReader || bookIDs.contains(key.bookID) }
        guard removingBooks.isEmpty, !workers.keys.contains(where: affected),
              !tokens.contains(where: { affected($0.key) && unfinished.contains($0.value) })
        else { throw LibraryEditError.pendingInk }
        removingBooks = bookIDs
    }

    func endRemoval(deleted: Bool) {
        if deleted {
            for (key, token) in tokens where removingBooks.contains(key.bookID) {
                detach(key, token: token)
            }
        }
        removingBooks.removeAll()
    }

    func notePencil(_ key: PageKey, token: UUID, awaiting: Bool) {
        guard tokens[key] == token else { return }
        if awaiting { unfinished.insert(token) } else { unfinished.remove(token) }
        writeProgress?(!workers.isEmpty || !unfinished.isEmpty)
    }

    func attach(_ key: PageKey) -> UUID {
        if let old = tokens[key] { notePencil(key, token: old, awaiting: false) }
        let token = UUID()
        tokens[key] = token
        return token
    }

    func detach(_ key: PageKey, token: UUID) {
        guard tokens[key] == token else { return }
        notePencil(key, token: token, awaiting: false)
        tokens.removeValue(forKey: key)
        if workers[key] == nil { pages.removeValue(forKey: key) }
    }

    func restore(_ key: PageKey, token: UUID) async throws -> InkPage? {
        await workers[key]?.value
        guard token == tokens[key] else { throw CancellationError() }
        if let page = pages[key] { return page }
        let saved = try await store?.inkForEditing(key)
        guard token == tokens[key] else { throw CancellationError() }
        if pages[key] == nil { pages[key] = saved }
        return pages[key]
    }

    @discardableResult
    func accept(_ page: InkPage, for key: PageKey, token: UUID) -> Bool {
        guard !removingBooks.contains(key.bookID), tokens[key] == token, page.geometry.valid,
              page.revision > (pages[key]?.revision ?? 0),
              let drawing = try? PKDrawing(data: page.drawingData) else { return false }
        pages[key] = page
        enqueue(drawing, geometry: page.geometry, revision: page.revision, key: key, token: token)
        return true
    }

    func snapshot(_ key: PageKey) -> InkPage? { pages[key] }

    func enqueue(_ drawing: PKDrawing, geometry: PageGeometry, revision: UInt64, key: PageKey, token: UUID) {
        guard !removingBooks.contains(key.bookID), tokens[key] == token, let store, geometry.valid,
              revision > (pending[key]?.revision ?? 0) else { return }
        pending[key] = Edit(revision: revision, geometry: geometry, drawing: drawing)
        guard workers[key] == nil else { return }
        writeProgress?(true)
        workers[key] = Task {
            while let item = pending.removeValue(forKey: key) {
                let data = await Task.detached(priority: .userInitiated) { item.drawing.dataRepresentation() }.value
                let page = InkPage(revision: item.revision,geometry: item.geometry,drawingData: data)
                if (pages[key]?.revision ?? 0) <= item.revision { pages[key] = page }
                let written: Bool
                do {
                    written = try await store.saveInk(page, for: key)
                    if !written, pages[key]?.revision == item.revision {
                        pages.removeValue(forKey: key)
                    }
                } catch { written = false }
                writeResult?(.init(key: key, hasInk: !item.drawing.strokes.isEmpty, success: written))
                // 即便写入失败，ReaderStore 也保有待重试的版本。
                if tokens[key] == nil { pages.removeValue(forKey: key) }
            }
            workers.removeValue(forKey:key)
            writeProgress?(!workers.isEmpty || !unfinished.isEmpty)
        }
    }

    func flush() async {
        while let next = workers.values.first { await next.value }
    }
}
