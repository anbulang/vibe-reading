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
    private var workers: [PageKey: Task<Void, Never>] = [:]
    private let store: ReaderStore?
    var writeProgress: ((Bool) -> Void)?
    var writeResult: ((Bool) -> Void)?

    init(store: ReaderStore? = nil) { self.store = store }

    func attach(_ key: PageKey) -> UUID {
        let token = UUID()
        tokens[key] = token
        return token
    }

    func detach(_ key: PageKey, token: UUID) {
        guard tokens[key] == token else { return }
        tokens.removeValue(forKey: key)
        if workers[key] == nil { pages.removeValue(forKey: key) }
    }

    func restore(_ key: PageKey, token: UUID) async throws -> InkPage? {
        await workers[key]?.value
        if let page = pages[key] { return page }
        let saved = try await store?.loadInk(key)
        guard token == tokens[key] else { throw CancellationError() }
        if pages[key] == nil { pages[key] = saved }
        return pages[key]
    }

    @discardableResult
    func accept(_ page: InkPage, for key: PageKey, token: UUID) -> Bool {
        guard tokens[key] == token, page.geometry.valid, page.revision > (pages[key]?.revision ?? 0),
              let drawing = try? PKDrawing(data: page.drawingData) else { return false }
        pages[key] = page
        enqueue(drawing, geometry: page.geometry, revision: page.revision, key: key, token: token)
        return true
    }

    func snapshot(_ key: PageKey) -> InkPage? { pages[key] }

    func enqueue(_ drawing: PKDrawing, geometry: PageGeometry, revision: UInt64, key: PageKey, token: UUID) {
        guard tokens[key] == token, let store, geometry.valid,
              revision > (pending[key]?.revision ?? 0) else { return }
        pending[key] = Edit(revision: revision, geometry: geometry, drawing: drawing)
        guard workers[key] == nil else { return }
        writeProgress?(true)
        workers[key] = Task {
            while let item = pending.removeValue(forKey: key) {
                let data = await Task.detached(priority: .userInitiated) { item.drawing.dataRepresentation() }.value
                let page = InkPage(revision: item.revision,geometry: item.geometry,drawingData: data)
                if (pages[key]?.revision ?? 0) <= item.revision { pages[key] = page }
                do {
                    _ = try await store.saveInk(page, for: key)
                    if tokens[key] == nil { pages.removeValue(forKey:key) }
                    writeResult?(true)
                } catch { writeResult?(false) }
            }
            workers.removeValue(forKey:key)
            writeProgress?(!workers.isEmpty)
        }
    }

    func flush() async {
        while let next = workers.values.first { await next.value }
    }
}
