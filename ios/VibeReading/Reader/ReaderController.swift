import PDFKit

@MainActor
final class ReaderController: UIViewController {
    let pdf = PDFView()
    let selection = SelectionController()
    var sidebarInsets = UIEdgeInsets.zero
    let session: ReaderSession
    private(set) var bookID: String?
    private var laidOutSize = CGSize.zero
    private var changingDocument = false
    private weak var documentScroll: UIScrollView?
    private var scrollOffset: CGFloat?
    private var arrival = ChapterArrival()
    private var viewport: ReadingPosition?
    private var positionTimer: Timer?
    private var observing = false
    private var pendingLayout = false
    private let pencil = PencilInteractionController()
    private lazy var writingTouchGuard = WritingTouchGuard(session: session)
    lazy var overlays = PageOverlayProvider(session: session, pdf: pdf)

    init(session: ReaderSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        pdf.backgroundColor = .secondarySystemBackground
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        pdf.displayBox = .cropBox
        pdf.pageBreakMargins = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        pdf.pageShadowsEnabled = false
        pdf.pageOverlayViewProvider = overlays
        pdf.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pdf)
        NSLayoutConstraint.activate([
            pdf.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pdf.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pdf.topAnchor.constraint(equalTo: view.topAnchor),
            pdf.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        selection.attach(to: self)
        resume()
    }

    func resume() {
        guard isViewLoaded, !observing else { return }
        observing = true
        pencil.attach(to: self)
        pdf.addGestureRecognizer(writingTouchGuard)
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged),
                                              name: .PDFViewPageChanged, object: pdf)
        if pdf.document != nil {
            startPositionTimer()
            view.setNeedsLayout()
        }
    }

    func stop() {
        guard observing else { return }
        selection.cancel()
        captureState()
        observing = false
        observeScroll(nil)
        positionTimer?.invalidate()
        positionTimer = nil
        pencil.detach()
        pdf.removeGestureRecognizer(writingTouchGuard)
        NotificationCenter.default.removeObserver(self)
    }

    func refreshTools() {
        selection.refresh()
        let writing = session.tools.mode == .write
        if pdf.isInMarkupMode != writing { pdf.isInMarkupMode = writing }
        if writingTouchGuard.isEnabled != writing { writingTouchGuard.isEnabled = writing }
        overlays.updateTools()
    }

    func open(_ book: Book) {
        guard book.id != bookID, let doc = PDFDocument(url: book.url) else { return }
        selection.cancel()
        changingDocument = true
        observeScroll(nil)
        viewport = session.record.position
        overlays.capture()
        bookID = book.id
        overlays.bookID = book.id
        laidOutSize = .zero
        pdf.document = doc
        pdf.autoScales = false
        view.setNeedsLayout()
        changingDocument = false
        startPositionTimer()
    }

    private func startPositionTimer() {
        guard observing, positionTimer == nil else { return }
        positionTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.observePosition() }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard observing, pdf.bounds.width > 0, pdf.bounds.size != laidOutSize, let doc = pdf.document else { return }
        if session.tools.activity == .drawing {
            pendingLayout = true
            return
        }
        let menu = selection.menuForLayout
        selection.cancel()
        changingDocument = true
        scrollOffset = nil
        let firstLayout = laidOutSize == .zero
        laidOutSize = pdf.bounds.size
        // 刚重开时 currentPage 往往还是封面，横排正文和封面的适宽倍率可能不同。
        let target = viewport.flatMap { (0..<doc.pageCount).contains($0.pageIndex) ? doc.page(at: $0.pageIndex) : nil }
        let fit = target.map { fitScale(for: $0) } ?? fitScale
        setScaleLimits(fit: fit)
        pdf.scaleFactor = viewport?.scale(fit: fit, maximum: pdf.maxScaleFactor) ?? fit
        pdf.layoutDocumentView()
        if let saved = viewport, let target {
            let bounds = target.bounds(for:.cropBox)
            let point = saved.clamped(to: bounds)
            let center = pdf.convert(point,from:target)
            let topLeft = pdf.convert(CGPoint(x:center.x - pdf.bounds.width / 2,y:center.y),to:target)
            pdf.go(to: PDFDestination(page:target,at:topLeft))
        } else if firstLayout, let first = doc.page(at: 0) {
            // PDFKit 调整倍率时默认保留视图中心，新书需显式定位到页首。
            showPageStart(first)
        }
        overlays.relayout()
        changingDocument = false
        // 布局时暂时忽略了翻页通知。视口上缘可能露出上一章，页码仍按主要可见页显示。
        pageChanged()
        selection.restoreMenu(menu)
    }

    func captureState() {
        overlays.capture()
        observePosition()
    }

    func isVisible(_ page: PageKey) -> Bool {
        guard page.bookID == bookID, let doc = pdf.document else { return false }
        return pdf.visiblePages.contains { doc.index(for: $0) == page.index }
    }

    // 从书库切书时先等新文档完成布局。仅在回到阅读页后消费这一次明确的定位请求。
    func presentOutputLocation() {
        guard let target = session.pendingOutputLocation, observing, session.canNavigate,
              bookID == session.book?.id, !changingDocument, !pdf.bounds.isEmpty, laidOutSize == pdf.bounds.size,
              let document = pdf.document, let bookID else { return }
        session.pendingOutputLocation = nil
        func valid(_ key: PageKey) -> Bool {
            key.bookID == bookID && document.page(at: key.index) != nil
        }
        let error = "来源已变化，请回到输出重新核对。"
        // 并排时已扣除侧栏宽度。只有实际遮挡正文的浮层才有非零边距。
        let overlaid = sidebarInsets != .zero
        switch target {
        case .card(let id, let source):
            guard session.record.cards[id]?.source == source, valid(source.page) else { session.notice(error); return }
            if session.activeCardID != nil { session.closeConversation() }
            session.revealSidebar()
            if let anchor = source.text, !anchor.canLocate(in: document, bookID: bookID) {
                go(toPage: anchor.page.index)
                session.focus(on: id, reveal: true)
                session.notice("原卡选段待核对，已打开所在页。")
            } else {
                locateCard(id, collapseSidebar: false)
                session.focus(on: id, reveal: true, origin: session.focusOrigin)
            }
            session.rememberList(top: id, offset: 0)
        case .source(let source):
            guard valid(source.page), source.text?.canLocate(in: document, bookID: bookID) != false
            else { session.notice(error); return }
            if overlaid { session.showsSidebar = false }
            if !go(to: source) { session.notice(error) }
        case .page(let key):
            guard valid(key) else { session.notice(error); return }
            if overlaid { session.showsSidebar = false }
            go(toPage: key.index)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentOutputLocation()
    }

    private func observePosition() {
        guard observing else { return }
        if session.pendingOutputLocation != nil, view.window != nil { presentOutputLocation() }
        selection.checkViewport()
        if pendingLayout && session.tools.activity != .drawing {
            pendingLayout = false
            view.setNeedsLayout()
            return
        }
        guard !changingDocument, !session.busy, !pdf.bounds.isEmpty, pdf.bounds.size == laidOutSize,
              let doc = pdf.document, bookID == session.book?.id else { return }
        pageChanged()
        // 从两章交界滚回原页，当前页可能始终没变，PDFKit 不会再发翻页通知。
        // 跨页保存时正文停在圈选页，目标卡的原文可以远在屏幕之外。
        if let id = session.focusedCardID, let card = session.record.cards[id],
           session.chapter?.pages.contains(card.source.page.index) == false,
           !isVisible(session.focusOrigin.lassoPage ?? card.source.page) {
            session.focus(on: nil)
        }
        let top = CGPoint(x:pdf.bounds.midX, y:pdf.bounds.minY)
        guard let page = pdf.page(for: top,nearest:true) else { return }
        let index = doc.index(for:page)
        guard index != NSNotFound else { return }
        let point = pdf.convert(top,to:page)
        let ratio = pdf.scaleFactor / fitScale(for: page)
        let position = ReadingPosition(pageIndex:index, pagePoint:point, fitRatio:ratio)
        guard position.isValid else { return }
        let saved = ReadingPosition(pageIndex:index, pagePoint:position.clamped(to:page.bounds(for:.cropBox)), fitRatio:ratio)
        if let held = viewport, held.pageIndex == index,
           abs(held.fitRatio - ratio) < 0.001, hypot(held.pagePoint.x - saved.pagePoint.x, held.pagePoint.y - saved.pagePoint.y) < 0.1 { return }
        viewport = saved
        session.savePosition(saved)
    }

    var fitScale: CGFloat {
        guard let page = pdf.currentPage ?? pdf.document?.page(at: 0) else { return 1 }
        return fitScale(for: page)
    }

    private func fitScale(for page: PDFPage) -> CGFloat {
        let box = page.bounds(for: .cropBox)
        let width = page.rotation % 180 == 0 ? box.width : box.height
        return max(0.01, pdf.bounds.width / max(1, width))
    }

    private func setScaleLimits(fit: CGFloat) {
        if abs(pdf.minScaleFactor - fit) > 0.0001 { pdf.minScaleFactor = fit }
        if abs(pdf.maxScaleFactor - fit * 5) > 0.0001 { pdf.maxScaleFactor = fit * 5 }
    }

    @objc private func pageChanged() {
        guard observing, !changingDocument, let document = pdf.document, let current = pdf.currentPage,
              session.book?.id == bookID else { return }
        let number = document.index(for: current)
        guard number != NSNotFound else { return }
        if session.page != number {
            selection.cancel()
            session.page = number
        }
        if pdf.bounds.size == laidOutSize, pdf.bounds.width > 0 {
            setScaleLimits(fit: fitScale(for: current))
            observeChapterEnd(page: current, number: number)
        }
    }

    // 观察 PDF 正文已有的手势，不添加识别器，也不接管滚动代理。
    private func observeScroll(_ scroll: UIScrollView?) {
        documentScroll?.panGestureRecognizer.removeTarget(self, action: #selector(documentPanned))
        documentScroll = scroll
        scroll?.panGestureRecognizer.addTarget(self, action: #selector(documentPanned))
        scrollOffset = nil
        arrival = ChapterArrival()
    }

    @objc private func documentPanned(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            // 布局或原文定位后首次滚动，先记录当前位置。
            scrollOffset = nil
            pageChanged()
            scrollOffset = documentScroll?.contentOffset.y
        case .changed, .ended: pageChanged()
        case .cancelled, .failed: scrollOffset = nil
        default: break
        }
    }

    private func observeChapterEnd(page: PDFPage, number: Int) {
        guard let book = session.book else { return }
        var ancestor = pdf.documentView?.superview
        while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
        if ancestor !== documentScroll { observeScroll(ancestor as? UIScrollView) }
        guard let scroll = documentScroll else { return }
        let y = scroll.contentOffset.y
        // 最后一次位置采样可能在减速刚结束时到达。旋转、跳页与文档切换都会清除手势起点。
        let previousY = scrollOffset
        if previousY != nil {
            let moving = scroll.isDragging || scroll.isDecelerating || scroll.panGestureRecognizer.state == .ended
            scrollOffset = moving ? y : nil
        }
        let frame = pdf.convert(page.bounds(for: .cropBox), from: page)
        if let end = arrival.sample(book: book, page: number, bottomVisible: frame.maxY <= pdf.bounds.maxY + 1,
                                    previousY: previousY, currentY: y, zooming: scroll.isZooming,
                                    zoomBouncing: scroll.isZoomBouncing) {
            session.organize(end, manual: false)
        }
    }

    func locateCard(_ id: UUID, collapseSidebar: Bool) {
        guard session.canNavigate, let card = session.record.cards[id],
              card.source.page.bookID == bookID, pdf.document?.page(at: card.source.page.index) != nil else { return }
        if collapseSidebar { session.showsSidebar = false }
        let reliable = go(to: card.source, flash: card.displayHighlight == nil)
        session.focus(on: id, origin: reliable ? .cardSource(AttachmentTarget(card)) : .reading)
        overlays.updateTools()
    }

    func locateCitation(_ anchor: TextAnchor) -> Bool {
        // 普通卡片即使失配仍能定位到大致区域，历史引用必须先逐行核对。
        guard session.canNavigate, let bookID, session.book?.id == bookID,
              let document = pdf.document, anchor.canLocate(in: document, bookID: bookID) else {
            session.notice("这条引用与原文不符，请核对原书。")
            return false
        }
        return go(to: .text(anchor), flash: true)
    }

    @discardableResult
    func go(to source: CardSource, flash: Bool = true) -> Bool {
        let key = source.page
        guard bookID == key.bookID, let target = pdf.document?.page(at: key.index),
              session.canNavigate else { return false }
        selection.cancel()
        let reliable = source.text.map { !$0.needsReview && $0.matches(target) } ?? true
        if !reliable { session.notice("请核对原文") }
        scrollOffset = nil
        viewport = nil
        let rect = source.region
        let box = target.bounds(for: .cropBox)
        let point = pdf.convert(CGPoint(x: rect.midX, y: rect.maxY), from: target)
        let inset = CGPoint(x: point.x - pdf.bounds.width / 2, y: point.y - pdf.bounds.height * 0.28)
        let top = pdf.convert(inset, to: target)
        pdf.go(to: PDFDestination(page: target, at: CGPoint(x: max(box.minX, min(top.x, box.maxX)),
                                                           y: max(box.minY, min(top.y, box.maxY)))))
        session.page = key.index
        if flash {
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.overlays.flash(source)
            }
        }
        return reliable
    }

    func adjustSelection(for id: UUID, collapseSidebar: Bool) {
        guard let card = session.editableCard(id), let anchor = card.source.text,
              anchor.page.bookID == bookID, let page = pdf.document?.page(at: anchor.page.index),
              anchor.matches(page) else {
            session.notice("暂时无法定位选段，请核对原文")
            return
        }
        view.window?.endEditing(true)
        if session.tools.activity == .editing { session.tools.activity = .idle }
        if session.tools.current == .lasso { session.cancelAttachment() }
        session.tools.choose(.select)
        if collapseSidebar {
            session.showsSidebar = false
            sidebarInsets = .zero
        }
        refreshTools()
        locateCard(id, collapseSidebar: false)
        selection.present(anchor)
    }

    private func showPageStart(_ page: PDFPage) {
        // 旋转页的屏幕左上角未必对应 PDF 的最小 x、最大 y。
        let rect = pdf.convert(page.bounds(for: .cropBox), from: page)
        let point = pdf.convert(CGPoint(x: rect.minX, y: rect.minY), to: page)
        pdf.go(to: PDFDestination(page: page, at: point))
    }

    func go(toPage index: Int) {
        guard session.canNavigate, let doc = pdf.document, (0..<doc.pageCount).contains(index),
              let target = doc.page(at: index) else { return }
        selection.cancel()
        scrollOffset = nil
        viewport = nil
        showPageStart(target)
        session.page = index
    }
}
