import PDFKit

@MainActor
final class ReaderController: UIViewController {
    let pdf = PDFView()
    let session: ReaderSession
    private(set) var bookID: String?
    private var laidOutSize = CGSize.zero
    private var changingDocument = false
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
        pencil.attach(to: self)
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged),
                                              name: .PDFViewPageChanged, object: pdf)
    }

    func stop() {
        overlays.capture()
        pencil.detach()
        NotificationCenter.default.removeObserver(self)
    }

    func refreshTools() {
        let writing = session.tools.mode == .write
        if pdf.isInMarkupMode != writing { pdf.isInMarkupMode = writing }
        overlays.updateTools()
    }

    func open(_ book: Book) {
        guard book.id != bookID, let doc = PDFDocument(url: book.url) else { return }
        changingDocument = true
        overlays.capture()
        bookID = book.id
        overlays.bookID = book.id
        laidOutSize = .zero
        pdf.document = doc
        pdf.autoScales = false
        view.setNeedsLayout()
        changingDocument = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard pdf.bounds.width > 0, pdf.bounds.size != laidOutSize, pdf.document != nil else { return }
        laidOutSize = pdf.bounds.size
        let fit = fitScale
        pdf.minScaleFactor = fit
        pdf.maxScaleFactor = fit * 5
        pdf.scaleFactor = fit
        overlays.relayout()
    }

    var fitScale: CGFloat {
        guard let page = pdf.currentPage ?? pdf.document?.page(at: 0) else { return 1 }
        let box = page.bounds(for: .cropBox)
        let width = page.rotation % 180 == 0 ? box.width : box.height
        return max(0.01, pdf.bounds.width / max(1, width))
    }

    @objc private func pageChanged() {
        guard !changingDocument, let document = pdf.document, let current = pdf.currentPage,
              session.book?.id == bookID else { return }
        let number = document.index(for: current)
        if number != NSNotFound, session.page != number { session.page = number }
    }

    func go(toPage index: Int) {
        guard let doc = pdf.document, (0..<doc.pageCount).contains(index), let target = doc.page(at: index) else { return }
        let box = target.bounds(for: .cropBox)
        pdf.go(to: PDFDestination(page: target, at: CGPoint(x: box.minX, y: box.maxY)))
        session.page = index
    }
}
