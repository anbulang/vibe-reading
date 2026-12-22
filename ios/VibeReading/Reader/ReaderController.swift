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
    private var viewport: ReadingPosition?
    private var positionTimer: Timer?
    private var observing = false
    private var pendingLayout = false
    private let pencil = PencilInteractionController()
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
        positionTimer?.invalidate()
        positionTimer = nil
        pencil.detach()
        NotificationCenter.default.removeObserver(self)
    }

    func refreshTools() {
        selection.refresh()
        let writing = session.tools.mode == .write
        if pdf.isInMarkupMode != writing { pdf.isInMarkupMode = writing }
        overlays.updateTools()
    }

    func open(_ book: Book) {
        guard book.id != bookID, let doc = PDFDocument(url: book.url) else { return }
        selection.cancel()
        changingDocument = true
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
        let firstLayout = laidOutSize == .zero
        laidOutSize = pdf.bounds.size
        // 书封和正文的宽度、旋转可能不同。先定位保存的锚点页，再计算适宽倍率。
        let anchor = viewport.flatMap { position -> PDFPage? in
            guard (0..<doc.pageCount).contains(position.pageIndex) else { return nil }
            return doc.page(at: position.pageIndex)
        }
        let fit = anchor.map { fitScale(for: $0) } ?? fitScale
        pdf.minScaleFactor = fit
        pdf.maxScaleFactor = fit * 5
        pdf.scaleFactor = viewport?.scale(fit: fit, maximum: pdf.maxScaleFactor) ?? fit
        pdf.layoutDocumentView()
        if let saved = viewport, let target = anchor {
            let bounds = target.bounds(for:.cropBox)
            let point = saved.clamped(to: bounds)
            let center = pdf.convert(point,from:target)
            let topLeft = pdf.convert(CGPoint(x:center.x - pdf.bounds.width / 2,y:center.y),to:target)
            pdf.go(to: PDFDestination(page:target,at:topLeft))
        } else if firstLayout, let first = pdf.document?.page(at: 0) {
            // PDFKit 调整倍率时默认保留视图中心，新书需显式定位到页首。
            showPageStart(first)
        }
        overlays.relayout()
        changingDocument = false
        selection.restoreMenu(menu)
    }

    func captureState() {
        overlays.capture()
        observePosition()
    }

    private func observePosition() {
        guard observing else { return }
        selection.checkViewport()
        if pendingLayout && session.tools.activity != .drawing {
            pendingLayout = false
            view.setNeedsLayout()
            return
        }
        guard !changingDocument, !session.busy, !pdf.bounds.isEmpty, pdf.bounds.size == laidOutSize,
              let doc = pdf.document, bookID == session.book?.id else { return }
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

    @objc private func pageChanged() {
        guard observing, !changingDocument, let document = pdf.document, let current = pdf.currentPage,
              session.book?.id == bookID else { return }
        let number = document.index(for: current)
        if number != NSNotFound, session.page != number {
            selection.cancel()
            session.page = number
        }
    }

    func locateCard(_ id: UUID, collapseSidebar: Bool) {
        guard session.canNavigate, let card = session.record.cards[id],
              card.source.page.bookID == bookID, pdf.document?.page(at: card.source.page.index) != nil else { return }
        if collapseSidebar { session.showsSidebar = false }
        go(to: card.source, flash: card.displayHighlight == nil)
        session.focus(on: id)
        overlays.updateTools()
    }

    func go(to source: CardSource, flash: Bool = true) {
        let key = source.page
        guard bookID == key.bookID, let target = pdf.document?.page(at: key.index),
              session.canNavigate else { return }
        selection.cancel()
        if let text = source.text, text.needsReview || !text.matches(target) {
            session.notice("请核对原文")
        }
        viewport = nil
        let rect = source.region
        let box = target.bounds(for: .cropBox)
        let point = pdf.convert(CGPoint(x: rect.midX, y: rect.maxY), from: target)
        let inset = CGPoint(x: point.x - pdf.bounds.width / 2, y: point.y - pdf.bounds.height * 0.28)
        let top = pdf.convert(inset, to: target)
        pdf.go(to: PDFDestination(page: target, at: CGPoint(x: max(box.minX, min(top.x, box.maxX)),
                                                           y: max(box.minY, min(top.y, box.maxY)))))
        session.page = key.index
        guard flash else { return }
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.overlays.flash(source)
        }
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
        viewport = nil
        showPageStart(target)
        session.page = index
    }
}
