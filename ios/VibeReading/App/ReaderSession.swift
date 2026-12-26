import SwiftUI

/// 只记录两种提示是否展示过。测试书库默认只保存在内存，不影响个人书库。
private struct FirstSaveTips {
    enum Tip: String {
        case card = "vr.tip.savedCard", ink = "vr.tip.savedInk"
        var text: String { self == .card ? "已存入本章卡片" : "已保存到原页" }
    }
    private let defaults: UserDefaults?
    private var shown: Set<Tip> = []
    var newCards: Set<UUID> = []
    private(set) var announcedCard: UUID?
    var inkPages: Set<PageKey> = []

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        for tip in [Tip.card, .ink] where defaults?.bool(forKey: tip.rawValue) == true {
            shown.insert(tip)
        }
    }

    mutating func noteCard(_ id: UUID) {
        if !shown.contains(.card) { newCards.insert(id) }
    }

    mutating func noteInk(_ result: InkSession.WriteResult) {
        guard !shown.contains(.ink) else { return }
        if result.hasInk { inkPages.insert(result.key) }
        else { inkPages.remove(result.key) }
    }

    mutating func next(in cards: ChapterCards) -> String? {
        let tip: Tip
        if let id = newCards.first(where: { cards[$0]?.displayHighlight != nil }) {
            tip = .card
            announcedCard = id
            newCards.removeAll()
        } else if !inkPages.isEmpty {
            tip = .ink
            inkPages.removeAll()
        } else { return nil }
        shown.insert(tip)
        defaults?.set(true, forKey: tip.rawValue)
        return tip.text
    }
}

@MainActor @Observable
final class ReaderSession {
    let library: BookLibrary
    let explanation: any ExplanationProviding
    let cloudSettings: CloudSettings
    let lookup: CloudLookup
    let conversationRequests = ConversationRequests()
    @ObservationIgnored lazy var organization = OrganizationCoordinator(
        library: library, store: store, settings: cloudSettings, ink: ink
    ) { [weak self] in
        guard let self, let book else { return nil }
        return .init(book: book, cards: record.cards, readOnly: readOnly)
    }
    var cloudConfirmation: CloudConfirmation?
    var pendingOutputLocation: OrganizationReview.Destination?
    let store: ReaderStore
    let ink: InkSession
    let removals = CardRemovalHistory()
    @ObservationIgnored weak var controller: ReaderController?
    private(set) var book: Book?
    var record = ReaderRecord() {
        didSet {
            if oldValue.cards != record.cards { organization.sourceDidChange() }
        }
    }
    var page = 0 {
        didSet {
            guard page != oldValue, let focusedCardID,
                  let card = record.cards[focusedCardID],
                  chapter?.pages.contains(card.source.page.index) != true else { return }
            if let source = focusOrigin.lassoPage, controller?.isVisible(source) == true { return }
            focus(on: nil)
        }
    }
    var activeCardID: UUID? {
        didSet { if oldValue != activeCardID { viewingCitation = false } }
    }
    // 窄栏回看引用时暂时让出纸面，保留当前对话和消息位置。
    var viewingCitation = false
    // 定位原文不发起解释。每次明确点选都允许把滚远的列表移回同一张卡。
    struct CardReveal: Equatable {
        let id: UUID
        private let event = UUID()
        init(id: UUID) { self.id = id }
    }
    private(set) var focusedCardID: UUID?
    enum FocusOrigin {
        case reading
        case cardSource(AttachmentTarget)
        case savedInk(PageKey)

        var lassoPage: PageKey? {
            if case .savedInk(let page) = self { return page }
            return nil
        }
    }
    private(set) var focusOrigin = FocusOrigin.reading
    var cardReveal: CardReveal?

    func focus(on id: UUID?, reveal: Bool = false, origin: FocusOrigin = .reading) {
        focusedCardID = id
        focusOrigin = origin
        cardReveal = reveal ? id.map { CardReveal(id: $0) } : nil
    }

    func revealSidebar() {
        // 同一张卡再次打开时 ID 不变，也要退出窄屏的引用回看。
        viewingCitation = false
        showsSidebar = true
        syncPreferences()
    }

    func focusMark(_ id: UUID, existing: Bool, markY: CGFloat? = nil) {
        guard let book, let card = record.cards[id], card.source.page.bookID == book.id,
              card.displayHighlight != nil else { return }
        if existing {
            if activeCardID != nil, activeCardID != id { closeConversation() }
            panelMarkY = markY
            revealSidebar()
        }
        guard activeCardID == nil else { return }
        focus(on: id, reveal: true)
        // 瞬时滚动可能不会发出 idle，先保存目标，再让后来的手动滚动覆盖。
        if showsSidebar { rememberList(top: id, offset: 0) }
    }

    var attachmentPreview: InkAttachment?
    var attachmentStrokeCount = 0
    var attachmentAnchor = CGRect.zero
    var attachmentSaving = false
    var toolBeforeLasso: ToolState?
    @ObservationIgnored private var holdingRecord = false
    // 两章交界时可以点到邻章的高亮。侧栏跟随选中的卡，页码仍由 PDFView 决定。
    var cardChapter: Chapter? {
        guard tools.mode == .select || focusOrigin.lassoPage != nil,
              let focusedCardID, let card = record.cards[focusedCardID],
              let book, card.source.page.bookID == book.id else { return chapter }
        let listPage = book.pageForCardList(current: page, source: card.source.page.index,
                                            interaction: focusOrigin.lassoPage?.index)
        return book.chapter(containing: listPage)
    }

    var chapterItems: [ReadingCard] {
        guard let book, let chapter = cardChapter else { return [] }
        return cards(in: chapter, bookID: book.id)
    }

    func cards(inChapterAt source: PageKey) -> [ReadingCard] {
        guard let book, source.bookID == book.id,
              let chapter = book.chapter(containing: source.index) else { return [] }
        return cards(in: chapter, bookID: book.id)
    }

    private func cards(in chapter: Chapter, bookID: String) -> [ReadingCard] {
        return record.cards.items.filter {
            $0.source.page.bookID == bookID && chapter.pages.contains($0.source.page.index)
        }
    }

    @discardableResult
    func apply(_ action: CardAction, to anchor: TextAnchor, refining previous: UUID? = nil) -> UUID? {
        guard !readOnly, !busy, tools.mode == .select, anchor.valid,
              let book, book.id == anchor.page.bookID, anchor.page.index < book.pageCount else { return nil }
        focusOrigin = .reading
        let count = record.cards.items.count
        let id = record.cards.upsert(anchor, action: action, refining: previous)
        if previous == nil, record.cards.items.count > count {
            saveTips.noteCard(id)
            if removals.last != nil { removals.trackRedraw(id, for: anchor.key) }
        }
        removals.forgetHighlight(on: id)
        if let previous, previous != id { clearMissingListPosition(previous) }
        switch action {
        case .mark:
            // 选中就能继续阅读，保留侧栏开合、正在看的对话和正文宽度。
            syncPreferences()
            changed(immediate: true)
        case .explain:
            // 直接滑到「解释」时同样标记，但不覆盖原有颜色。
            if record.cards[id]?.displayHighlight == nil, record.cards[id]?.highlightPreference != .removed {
                record.cards.update(id) { $0.mark(.yellow) }
            }
            openExplanation(cardID: id)
        }
        return id
    }

    func clearMissingListPosition(_ id: UUID) {
        guard record.cards[id] == nil else { return }
        discardMarkTip(for: id)
        if record.listPosition?.top == id { record.listPosition = nil }
        if focusedCardID == id { focus(on: nil) }
    }

    func discardMarkTip(for id: UUID) {
        saveTips.newCards.remove(id)
        if saveTips.announcedCard == id, toast == FirstSaveTips.Tip.card.text { toast = nil }
    }

    var tools = ToolState() {
        didSet {
            guard oldValue.mode != tools.mode, let controller else { return }
            // 启用和停用画布都会转移焦点。在 SwiftUI 刷新前切换，避免响应链重入。
            controller.overlays.updateTools()
            // 停用后焦点可能从 PencilKit 子视图转给画布，只结束 PDF 内的编辑。
            if tools.mode == .select { controller.pdf.endEditing(true) }
        }
    }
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
    var busy = false {
        didSet {
            guard oldValue != busy else { return }
            if busy { conversationRequests.beginTransition() }
            else { for reply in conversationRequests.endTransition() { deliver(reply) } }
        }
    }
    var readOnly = false
    var pendingReadOnlyImport: URL?
    var message: String?
    var saveFailed = false {
        didSet {
            if saveFailed, toast == FirstSaveTips.Tip.card.text || toast == FirstSaveTips.Tip.ink.text { toast = nil }
        }
    }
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
    @ObservationIgnored private var saveTips: FirstSaveTips

    init(root: URL = BookLibrary.defaultRoot, tipDefaults: UserDefaults? = nil,
         cloudSettings: CloudSettings? = nil, lookup: CloudLookup = .init(),
         writer: @escaping ReaderStore.Write = AtomicFiles.write,
         writeOrganization: @escaping BookLibrary.Write = AtomicFiles.write,
         explanation: any ExplanationProviding = LocalExplanation()) {
        saveTips = FirstSaveTips(defaults: tipDefaults ?? (root == BookLibrary.defaultRoot ? .standard : nil))
        self.explanation = explanation
        self.lookup = lookup
        if let cloudSettings { self.cloudSettings = cloudSettings }
        else if root == BookLibrary.defaultRoot { self.cloudSettings = .live() }
        else {
            // 注入目录的测试与 DEBUG 样书不读取设备配置，沿用本地解释。
            let local = CloudSettings()
            try? local.disable()
            self.cloudSettings = local
        }
        library = BookLibrary(root: root, writeOrganization: writeOrganization)
        store = ReaderStore(root: root, write: writer)
        ink = InkSession(store:store)
        self.cloudSettings.onRevoke = { [weak self] in self?.revokeCloudRequests() }
        ink.writeProgress = { [weak self] writing in
            self?.inkSaving = writing
            if !writing { self?.showFirstSaveTip() }
        }
        ink.writeResult = { [weak self] result in
            guard let self else { return }
            if !result.success { saveFailed = true }
            if result.key.bookID == book?.id { saveTips.noteInk(result) }
        }
    }

    private func showFirstSaveTip() {
        // 等待两条写入队列排空。失败时保留候选，重试或擦除后再核对。
        guard !saveFailed, !saving, !inkSaving, !busy, !readOnly, toast == nil,
              let text = saveTips.next(in: record.cards) else { return }
        notice(text)
    }

    func notice(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled {
                self?.toast = nil
                self?.showFirstSaveTip()
            }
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
        catch { message = "上次的书未能打开。请在书库点「添加 PDF」→「打开一本」重新选择原件，或选择其他书。" }
    }

    func load(_ file: URL?, allowReadOnly: Bool = false) async {
        guard let file, canNavigate else { return }
        do { try await open(.file(file), allowReadOnly: allowReadOnly) }
        catch is CancellationError { }
        catch LibraryError.damagedRecord { pendingReadOnlyImport = file }
        catch { message = LibraryError.openingMessage(error) }
    }

    private var loadRecord: BookRecord<ReaderRecord>.Loader {
        { [store] id in try await store.loadForOpening(id) }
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
            book?.applyRename(renamed)
            organization.sourceDidChange()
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
        } else {
            await ink.flush()
            await conversationRequests.flush()
        }
        try ink.beginRemoval(of: ids, closingReader: current)
        var deleted = false
        defer { ink.endRemoval(deleted: deleted) }
        // saveFailed 保留全库的重试入口。已结束的写入只保护本次选中的书，包括当前书。
        guard try await !store.hasPending(for: ids) else { throw LibraryError.unsaved }
        let result = try await library.delete(confirmed)
        deleted = true
        conversationRequests.invalidate { ids.contains($0.bookID) }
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
        organization.reset()
        pendingOutputLocation = nil
        delay?.cancel()
        dirty = false
        saveTips.newCards.removeAll()
        saveTips.inkPages.removeAll()
        toastTask?.cancel()
        toast = nil
        removals.clear()
        panelMarkY = nil
        focus(on: nil)
        activeCardID = nil
        cloudConfirmation = nil
        record = incoming
        record.cards.recoverInterruptedRequests(retaining: conversationRequests.activeRequests)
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
        if sameBook, book?.chapterRevision != updated.chapterRevision || updated.chapterLoadFailed {
            organization.reset()
        }
        book = updated
        Task { [weak self] in try? await self?.organization.reload() }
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
            showFirstSaveTip()
        }
    }

    func flush() async {
        controller?.captureState()
        syncPreferences()
        delay?.cancel()
        enqueueRecord()
        await recordWriter?.value
        await ink.flush()
        await conversationRequests.flush()
        if await store.hasPending { saveFailed = true }
    }

    func retry() async {
        await flush()
        do {
            try await library.recoverDeletion()
            try await store.retryPending()
            saveFailed = await store.hasPending
            showFirstSaveTip()
        } catch is ReaderStore.VersionConflict {
            saveFailed = true
            message = "磁盘上已有其他版本，本次修改未写入。请先另行保留修改，再重新启动阅读器以读取磁盘版本。"
        } catch { saveFailed = true }
    }

    func commitAttachment(_ change: AttachmentChange, suggestion: AttachmentTarget? = nil) async throws {
        let inkPage = change.attachment.page
        guard let book, !attachmentSaving, !chapterSaving, !busy, !readOnly, change.attachment == attachmentPreview,
              inkPage.bookID == book.id, let chapter = book.chapter(containing: inkPage.index) else {
            throw LibraryError.damaged
        }
        attachmentSaving = true
        var succeeded = false
        defer {
            holdingRecord = false
            attachmentSaving = false
            if succeeded { cancelAttachment() }
            if dirty { enqueueRecord() }
        }
        // 首次等待前已锁定预览。重试旧写入期间也不能返回改选或再次提交。
        if saveFailed { await retry() } else { await flush() }
        guard !saveFailed, self.book?.id == book.id, change.attachment == attachmentPreview else { throw LibraryError.damaged }
        // 刷新原页记录期间可能发生翻页或目标失效，不能沿用预览时的判断。
        if let suggestion {
            guard case .append(let id, _) = change, id == suggestion.id,
                  suggestion == quickCopyTarget else { throw LibraryError.damaged }
        }
        let destination: UUID
        switch change {
        case .create:
            destination = UUID()
        case .append(let id, _), .replace(let id, _, _):
            guard let card = record.cards[id], card.source.page.bookID == book.id,
                  chapter.pages.contains(card.source.page.index) else { throw LibraryError.damaged }
            destination = id
        }
        holdingRecord = true
        var next = record
        next.cards = try AttachmentEditor.applying(change, to: record.cards, newCardID: destination)
        next.revision += 1
        next.showsSidebar = true
        next.listPosition = CardListPosition(top: destination, offset: 0)
        try await store.commitPreview(next, for: book.id)

        // 等待文件替换时，前一张卡可能收到回答。保留最新会话和实际视口，只发布这次笔迹变动。
        for card in record.cards.items where next.cards[card.id]?.chat != card.chat {
            next.cards.update(card.id) { $0.chat = card.chat }
        }
        record.cards = next.cards
        record.revision = next.revision
        record.showsSidebar = true
        record.listPosition = next.listPosition
        activeCardID = nil
        showsSidebar = true
        focus(on: destination, reveal: true, origin: .savedInk(change.attachment.page))
        succeeded = true
    }

    /// 等待采纳写盘期间，暂停普通保存并暂存对话回复，不改变阅读视口、侧栏和草稿。
    func withReviewLock(_ operation: () async throws -> Void) async throws {
        guard canNavigate, !readOnly, attachmentPreview == nil else { throw LibraryError.busy }
        busy = true
        defer {
            holdingRecord = false
            if dirty { enqueueRecord() }
            busy = false
        }
        await flush()
        guard !saveFailed, !inkSaving else { throw LibraryError.unsaved }
        holdingRecord = true
        try await operation()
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
