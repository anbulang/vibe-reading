import SwiftUI

@MainActor @Observable
final class ReaderSession {
    let library: BookLibrary
    let explanation: any ExplanationProviding
    let store: ReaderStore
    let ink: InkSession
    let removals = CardRemovalHistory()
    @ObservationIgnored weak var controller: ReaderController?
    private(set) var book: Book?
    var record = ReaderRecord()
    var page = 0 {
        didSet {
            guard page != oldValue, let focusedCardID,
                  let card = record.cards[focusedCardID] else { return }
            if chapter?.pages.contains(card.source.page.index) != true { focus(on: nil) }
        }
    }
    var activeCardID: UUID?
    // 定位原文不发起解释。每次明确点选都允许把滚远的列表移回同一张卡。
    struct CardReveal: Equatable {
        let id: UUID
        private let event = UUID()
        init(id: UUID) { self.id = id }
    }
    private(set) var focusedCardID: UUID?
    var cardReveal: CardReveal?

    func focus(on id: UUID?, reveal: Bool = false) {
        focusedCardID = id
        cardReveal = reveal ? id.map { CardReveal(id: $0) } : nil
    }

    func focusMark(_ id: UUID, existing: Bool, markY: CGFloat? = nil) {
        guard let book, let card = record.cards[id], card.source.page.bookID == book.id,
              card.displayHighlight != nil else { return }
        if existing {
            if activeCardID != nil, activeCardID != id { closeConversation() }
            page = book.pageForCardList(current: page, source: card.source.page.index)
            panelMarkY = markY
            showsSidebar = true
            syncPreferences()
        }
        guard activeCardID == nil else { return }
        focus(on: id, reveal: true)
        // 瞬时滚动可能不会发出 idle，先保存目标，再让后来的手动滚动覆盖。
        if showsSidebar { rememberList(top: id, offset: 0) }
    }

    var attachmentPreview: InkAttachment?
    var attachmentAnchor = CGRect.zero
    var attachmentSaving = false
    var toolBeforeLasso: ToolState?
    @ObservationIgnored private var holdingRecord = false
    var chapterItems: [ReadingCard] {
        guard let book else { return [] }
        return cards(inChapterAt: PageKey(bookID: book.id, index: page))
    }

    func cards(inChapterAt source: PageKey) -> [ReadingCard] {
        guard let book, source.bookID == book.id,
              let chapter = book.chapter(containing: source.index) else { return [] }
        return record.cards.items.filter {
            $0.source.page.bookID == book.id && chapter.pages.contains($0.source.page.index)
        }
    }

    @discardableResult
    func apply(_ action: CardAction, to anchor: TextAnchor, refining previous: UUID? = nil) -> UUID? {
        guard !readOnly, !busy, tools.mode == .select, anchor.valid,
              let book, book.id == anchor.page.bookID, anchor.page.index < book.pageCount else { return nil }
        let newSelection = previous == nil && removals.last != nil &&
            !record.cards.items.contains { $0.source.text?.key == anchor.key }
        let id = record.cards.upsert(anchor, action: action, refining: previous)
        if newSelection { removals.trackRedraw(id, for: anchor.key) }
        removals.forgetHighlight(on: id)
        if let previous, previous != id { clearMissingListPosition(previous) }
        page = book.pageForCardList(current: page, source: anchor.page.index)
        switch action {
        case .mark:
            // 选中就能继续阅读，保留侧栏开合、正在看的对话和正文宽度。
            syncPreferences()
            changed(immediate: true)
        case .explain:
            // 直接滑到「解释」时同样标记，但不覆盖原有颜色。
            if record.cards[id]?.displayHighlight == nil { record.cards.update(id) { $0.mark(.yellow) } }
            openExplanation(cardID: id)
        }
        return id
    }

    func clearMissingListPosition(_ id: UUID) {
        guard record.cards[id] == nil else { return }
        if record.listPosition?.top == id { record.listPosition = nil }
        if focusedCardID == id { focus(on: nil) }
    }

    var tools = ToolState()
    private(set) var panelMarkY: CGFloat?
    var showsSidebar = false {
        didSet { if !showsSidebar { panelMarkY = nil } }
    }
    private(set) var chapterSaving = false
    var canNavigate: Bool {
        !busy && !attachmentSaving && !chapterSaving && tools.activity != .drawing && tools.activity != .lasso
    }
    var canManageChapters: Bool {
        canNavigate && !readOnly && book?.chapterLoadFailed == false && attachmentPreview == nil &&
            (tools.activity == .idle || tools.activity == .editing)
    }
    var toast: String?
    var busy = false
    var readOnly = false
    var pendingReadOnlyImport: URL?
    var message: String?
    var saveFailed = false
    var saving = false
    var inkSaving = false
    var canReportSaved: Bool {
        book != nil && record.revision > 0 && !busy && !readOnly && !saving && !saveFailed &&
        !inkSaving && !attachmentSaving && !chapterSaving && tools.activity != .drawing
    }
    var chapter: Chapter? { book?.chapter(containing: page) }
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var delay: Task<Void, Never>?
    @ObservationIgnored private var recordWriter: Task<Void, Never>?
    @ObservationIgnored private var queued: (String,ReaderRecord)?
    @ObservationIgnored private var dirty = false

    init(root: URL = BookLibrary.defaultRoot, writer: @escaping ReaderStore.Write = AtomicFiles.write,
         explanation: any ExplanationProviding = LocalExplanation()) {
        self.explanation = explanation
        library = BookLibrary(root: root)
        store = ReaderStore(root: root, write: writer)
        ink = InkSession(store:store)
        ink.writeProgress = { [weak self] in self?.inkSaving = $0 }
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
            if let restored = try await library.current() {
                let saved = try await BookRecord(for: restored.id, load: loadRecord)
                let incoming = try saved.checked(for: restored, allowReadOnly: true)
                if incoming == nil {
                    message = "阅读记录暂时无法恢复，已保留原文件。本书以只读方式打开。"
                }
                publishBook(restored, incoming: incoming)
            }
        } catch is CancellationError { }
        catch { message = "上次的书未能打开。请在书库点「打开 PDF」重新选择原件，或选择其他书。" }
    }

    func load(_ file: URL?, allowReadOnly: Bool = false) async {
        guard let file, canNavigate else { return }
        do { try await open(.file(file), allowReadOnly: allowReadOnly) }
        catch is CancellationError { }
        catch LibraryError.damagedRecord { pendingReadOnlyImport = file }
        catch { message = LibraryError.openingMessage(error) }
    }

    private var loadRecord: BookRecord<ReaderRecord>.Loader {
        { [store] id in
            let record = try await store.loadRecord(id) ?? ReaderRecord()
            return (record, record.position?.pageIndex)
        }
    }

    func open(_ choice: BookChoice, allowReadOnly: Bool = false) async throws {
        guard canNavigate, attachmentPreview == nil else { throw LibraryError.busy }
        try Task.checkCancellation()
        if case .shelf(let id) = choice, let book, book.id == id {
            // 同一本书只核对副本，不能用旧存档覆盖现场，也要允许回去重试未保存的内容。
            busy = true
            defer { busy = false }
            guard try await library.isCurrent(book) else { throw LibraryError.damaged }
            return
        }
        if tools.current == .lasso { cancelAttachment() }
        controller?.selection.cancel()
        controller?.captureState()
        busy = true
        defer { busy = false }
        await flush()
        guard !saveFailed else { throw LibraryError.unsaved }
        let next = try await library.open(choice, allowReadOnly: allowReadOnly, loadRecord: loadRecord)
        if book?.id == next.book.id, readOnly == (next.record == nil) {
            publishChapters(of: next.book)
        } else {
            publishBook(next.book, incoming: next.record)
        }
    }

    func renameBook(_ item: ShelfBook, to title: String) async throws -> [ShelfBook] {
        guard canNavigate, attachmentPreview == nil else { throw LibraryError.busy }
        busy = true
        defer { busy = false }
        let books = try await library.rename(item, to: title)
        if book?.id == item.id, let renamed = books.first(where: { $0.id == item.id }) {
            book?.title = renamed.title
        }
        return books
    }

    func deleteBook(_ confirmed: ShelfBook) async throws -> BookDeletion {
        try await deleteBooks([confirmed])
    }

    func deleteBooks(_ confirmed: [ShelfBook]) async throws -> BookDeletion {
        guard canNavigate, attachmentPreview == nil else { throw LibraryError.busy }
        let ids = Set(confirmed.map(\.id))
        guard !ids.isEmpty, ids.count == confirmed.count else { throw LibraryEditError.stale }
        let current = book.map { ids.contains($0.id) } ?? false
        if current { controller?.captureState() }
        busy = true
        defer {
            busy = false
            if current {
                holdingRecord = false
                if dirty { enqueueRecord() }
            }
        }
        if current {
            await flush()
            // 等待笔迹时可能收到回答。排空已开始的保存，后续变更只在删除失败时写回。
            holdingRecord = true
            await recordWriter?.value
            guard !saveFailed else { throw LibraryError.unsaved }
        } else {
            await ink.flush()
        }
        try ink.beginRemoval(of: ids, closingReader: current)
        var deleted = false
        defer { ink.endRemoval(deleted: deleted) }
        guard try await !store.hasPending(for: ids) else { throw LibraryError.unsaved }
        let result = try await library.delete(confirmed)
        deleted = true
        for id in ids { controller?.overlays.discardOverlays(for: id) }
        if current {
            controller?.selection.cancel()
            controller = nil
            book = nil
            resetReadingState(ReaderRecord())
            readOnly = false
            saving = false
            toolBeforeLasso = nil
            pendingReadOnlyImport = nil
            message = nil
            toastTask?.cancel()
            toast = nil
        }
        return result
    }

    private func publishBook(_ next: Book, incoming: ReaderRecord?) {
        readOnly = incoming == nil
        resetReadingState(incoming ?? ReaderRecord())
        publishChapters(of: next)
    }

    private func resetReadingState(_ incoming: ReaderRecord) {
        delay?.cancel()
        dirty = false
        removals.clear()
        panelMarkY = nil
        focus(on: nil)
        activeCardID = nil
        record = incoming
        record.cards.recoverInterruptedRequests()
        tools = ToolState()
        tools.color = incoming.color
        tools.lastInk = incoming.inkTool
        if incoming.mode == .write { tools.choose(incoming.inkTool) }
        page = incoming.position?.pageIndex ?? 0
        showsSidebar = incoming.showsSidebar
    }

    // 只替换同一本书的目录。保留 PDF 视口、卡片集合和等待落盘的会话，避免重走换书流程。
    func saveChapters(_ draft: ChapterDraft) async throws {
        guard let current = book, canManageChapters else { throw ChapterStoreError.outdated }
        chapterSaving = true
        defer { chapterSaving = false }
        let updated = try await library.saveChapters(draft, for: current)
        publishChapters(of: updated)
    }

    private func publishChapters(of updated: Book) {
        let previousPages = chapter?.pages
        let sameBook = book?.id == updated.id
        book = updated
        if updated.chapterLoadFailed {
            let warning = ChapterStoreError.unreadable.localizedDescription + "暂时使用自动目录。"
            message = readOnly ? "阅读记录暂时无法恢复，本书只读。\n" + warning : warning
        }
        let newPages = chapter?.pages
        guard sameBook, previousPages != newPages else { return }

        func moved(_ id: UUID?) -> Bool {
            guard let id, let source = record.cards[id]?.source.page else { return false }
            return previousPages?.contains(source.index) == true && newPages?.contains(source.index) != true
        }
        if moved(activeCardID) {
            activeCardID = nil
            if tools.activity == .editing { tools.activity = .idle }
        }
        if moved(focusedCardID) {
            panelMarkY = nil
            focus(on: nil)
        }
    }

    func savePosition(_ position: ReadingPosition) {
        guard position.isValid, position != record.position else { return }
        // 只读书使用本次会话的空白记录，调整窗口或重建视图时保留视口，不写盘。
        record.position = position
        if !readOnly { changed() }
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
        guard let book, dirty, !readOnly, !holdingRecord else { return }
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
            try await library.recoverDeletion()
            try await store.retryPending()
            saveFailed = await store.hasPending
        } catch { saveFailed = true }
    }

    func commitAttachment(_ change: AttachmentChange) async throws {
        let inkPage = change.attachment.page
        guard let book, !attachmentSaving, !chapterSaving, !busy, !readOnly, change.attachment == attachmentPreview,
              inkPage.bookID == book.id, book.chapter(containing: inkPage.index) != nil else { throw LibraryError.damaged }
        attachmentSaving = true
        var succeeded = false
        defer {
            holdingRecord = false
            attachmentSaving = false
            if succeeded { cancelAttachment() }
            if dirty { enqueueRecord() }
        }
        await flush()
        guard !saveFailed, self.book?.id == book.id else { throw LibraryError.damaged }
        holdingRecord = true
        var next = record
        next.cards = try AttachmentEditor.applying(change, to: record.cards)
        let source: Int
        switch change {
        case .create:
            source = inkPage.index
        case .append(let id, _), .replace(let id, _, _):
            guard let card = next.cards[id] else { throw LibraryError.damaged }
            source = card.source.page.index
        }
        next.revision += 1
        next.showsSidebar = true
        try await store.commitPreview(next, for: book.id)

        // 等待文件替换时，前一张卡可能收到回答。保留最新会话和实际视口，只发布这次笔迹变动。
        for card in record.cards.items where next.cards[card.id]?.chat != card.chat {
            next.cards.update(card.id) { $0.chat = card.chat }
        }
        record.cards = next.cards
        record.revision = next.revision
        record.showsSidebar = true
        activeCardID = nil
        page = book.pageForCardList(current: page, source: source, interaction: inkPage.index)
        showsSidebar = true
        succeeded = true
    }

    func saveBeforeSuspension() {
        controller?.selection.cancel()
        let identifier = UIApplication.shared.beginBackgroundTask(withName: "保存阅读进度")
        Task {
            await flush()
            if identifier != .invalid { UIApplication.shared.endBackgroundTask(identifier) }
        }
    }
}
