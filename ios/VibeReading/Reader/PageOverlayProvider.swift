import PDFKit
import PencilKit

@MainActor
final class PageOverlayProvider: NSObject, @preconcurrency PDFPageOverlayViewProvider {
    let session: ReaderSession
    weak var pdf: PDFView?
    var bookID: String?
    private var active: [PageKey: InkCanvas] = [:]
    private var detached = Set<PageKey>()

    init(session: ReaderSession, pdf: PDFView) {
        self.session = session
        self.pdf = pdf
    }

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        guard let id = bookID, let doc = view.document, page.document === doc else { return nil }
        let key = PageKey(bookID: id, index: doc.index(for: page))
        guard key.index != NSNotFound else { return nil }
        detached.remove(key)
        if let layer = active[key] {
            layer.page = page
            layer.setNeedsLayout()
            return layer
        }
        let layer = InkCanvas(key: key, page: page, provider: self)
        active[key] = layer
        return layer
    }

    func pdfView(_ view: PDFView, willDisplayOverlayView overlayView: UIView, for page: PDFPage) {
        guard let layer = overlayView as? InkCanvas else { return }
        detached.remove(layer.key)
        layer.setNeedsLayout()
    }

    func pdfView(_ view: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
        guard let layer = overlayView as? InkCanvas else { return }
        layer.lasso.abandonStroke()
        layer.capture()
        detached.insert(layer.key)
        finishIfDetached(layer)
    }

    func finishIfDetached(_ layer: InkCanvas) {
        guard detached.contains(layer.key), !layer.usingTool, !layer.awaitingInk,
              active[layer.key] === layer else { return }
        detached.remove(layer.key)
        active.removeValue(forKey: layer.key)
        session.ink.detach(layer.key,token:layer.token)
    }

    func updateTools() { active.values.forEach { $0.updateTool() } }
    func capture() { active.values.forEach { $0.capture() } }
    func relayout() { active.values.forEach { $0.setNeedsLayout() } }

    func discardOverlays(for id: String) {
        if bookID == id { bookID = nil }
        for (key, layer) in active where key.bookID == id {
            layer.provider = nil
            active.removeValue(forKey: key)
            detached.remove(key)
        }
    }

    func flash(_ source: CardSource) {
        guard let layer = active[source.page], let geometry = layer.displayGeometry else { return }
        let frame = source.region.applying(geometry.canvasToPage.inverted()).insetBy(dx: -5, dy: -5)
        let border = UIView(frame: frame)
        border.isUserInteractionEnabled = false
        border.layer.cornerRadius = 6
        border.layer.borderColor = UIColor.systemBlue.cgColor
        border.layer.borderWidth = 2
        layer.addSubview(border)
        UIView.animate(withDuration: 0.65, delay: 0.55) { border.alpha = 0 }
            completion: { _ in border.removeFromSuperview() }
    }

    func undo(redo: Bool) {
        guard let id = session.book?.id, id == bookID, !session.busy, !session.readOnly, session.tools.activity == .idle,
              let document = pdf?.document, let visible = pdf?.currentPage, visible.document === document else { return }
        let index = document.index(for: visible)
        guard index != NSNotFound else { return }
        let current = PageKey(bookID: id, index: index)
        guard let page = active[current], !detached.contains(current), !page.awaitingInk,
              let manager = page.canvas.undoManager else { return }
        if redo { manager.redo() } else { manager.undo() }
    }
}
