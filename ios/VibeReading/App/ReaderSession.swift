import SwiftUI

@MainActor @Observable
final class ReaderSession {
    let library: BookLibrary
    let store: ReaderStore
    let ink: InkSession
    @ObservationIgnored weak var controller: ReaderController?
    private(set) var book: Book?
    var record = ReaderRecord()
    var page = 0
    var tools = ToolState()
    var showsSidebar = false
    var lastDrawn: PageKey?
    var toast: String?
    var busy = false
    var readOnly = false
    var message: String?
    var saveFailed = false
    var saving = false
    var chapter: Chapter? { book?.chapters.first { $0.pages.contains(page) } }
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var delay: Task<Void, Never>?
    @ObservationIgnored private var recordWriter: Task<Void, Never>?
    @ObservationIgnored private var queued: (String,ReaderRecord)?
    @ObservationIgnored private var dirty = false

    init(root: URL = BookLibrary.defaultRoot, writer: @escaping ReaderStore.Write = AtomicFiles.write) {
        library = BookLibrary(root: root)
        store = ReaderStore(root: root, write: writer)
        ink = InkSession(store:store)
        ink.writeResult = { [weak self] success in
            if !success { self?.saveFailed = true }
        }
    }

    func notice(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func restore() async {
        guard book == nil, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let restored = try await library.current() { await activate(restored) }
        } catch { message = "上次的书未能打开，请重新选择 PDF。" }
    }

    func load(_ file: URL?) async {
        guard let file, !busy, tools.activity != .drawing else { return }
        controller?.captureState()
        busy = true
        defer { busy = false }
        await flush()
        guard !saveFailed else { message = "这本书还有未保存的内容，请重试后再换书。"; return }
        do { await activate(try await library.importPDF(from: file)) }
        catch is CancellationError { }
        catch { message = (error as? LibraryError)?.errorDescription ?? "无法读取文件，请检查下载状态或访问权限。" }
    }

    private func activate(_ next: Book) async {
        guard book?.id != next.id else { return }
        let incoming: ReaderRecord
        do {
            incoming = try await store.loadRecord(next.id) ?? ReaderRecord()
            readOnly = false
        } catch {
            incoming = ReaderRecord()
            readOnly = true
            message = "阅读记录暂时无法恢复，已保留原文件。本书以只读方式打开。"
        }
        delay?.cancel()
        dirty = false
        record = incoming
        tools = ToolState()
        tools.color = incoming.color
        tools.lastInk = incoming.inkTool
        if incoming.mode == .write { tools.choose(incoming.inkTool) }
        page = min(next.pageCount - 1, incoming.position?.pageIndex ?? 0)
        lastDrawn = nil
        showsSidebar = incoming.showsSidebar
        book = next
    }

    func savePosition(_ position: ReadingPosition) {
        guard position.isValid, !readOnly, position != record.position else { return }
        record.position = position
        changed()
    }

    func syncPreferences() {
        guard record.mode != tools.mode || record.color != tools.color || record.inkTool != tools.lastInk ||
                record.showsSidebar != showsSidebar else { return }
        record.mode = tools.mode
        record.color = tools.color
        record.inkTool = tools.lastInk
        record.showsSidebar = showsSidebar
        changed()
    }

    func changed(immediate: Bool = false) {
        guard !readOnly, book != nil else { return }
        dirty = true
        saving = true
        delay?.cancel()
        if immediate { enqueueRecord(); return }
        delay = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.enqueueRecord() }
        }
    }

    private func enqueueRecord() {
        guard let book, dirty, !readOnly else { return }
        dirty = false
        record.revision += 1
        queued = (book.id,record)
        guard recordWriter == nil else { return }
        recordWriter = Task {
            while let (id,value) = queued {
                queued = nil
                do {
                    let saved = try await store.saveRecord(value,for:id)
                    if !saved && id == self.book?.id && value.revision == record.revision { saveFailed = true }
                } catch { saveFailed = true }
            }
            recordWriter = nil
            if !dirty { saving = false }
        }
    }

    func flush() async {
        controller?.captureState()
        syncPreferences()
        delay?.cancel()
        enqueueRecord()
        await recordWriter?.value
        await ink.flush()
        if await store.hasPending { saveFailed = true }
    }

    func retry() async {
        await flush()
        do {
            try await store.retryPending()
            saveFailed = await store.hasPending
        } catch { saveFailed = true }
    }

    func saveBeforeSuspension() {
        let identifier = UIApplication.shared.beginBackgroundTask(withName: "保存阅读进度")
        Task {
            await flush()
            if identifier != .invalid { UIApplication.shared.endBackgroundTask(identifier) }
        }
    }
}
