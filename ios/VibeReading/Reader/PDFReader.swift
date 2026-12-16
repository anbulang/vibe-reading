import SwiftUI
import PDFKit

struct PDFReader: UIViewControllerRepresentable {
    let book: Book
    let session: ReaderSession
    let sidebarOverlap: CGFloat

    func makeUIViewController(context: Context) -> ReaderController {
        let controller = ReaderController(session: session)
        session.controller = controller
        return controller
    }

    func updateUIViewController(_ reader: ReaderController, context: Context) {
        reader.loadViewIfNeeded()
        if reader.sidebarOverlap != sidebarOverlap {
            reader.selection.cancel()
            reader.sidebarOverlap = sidebarOverlap
        }
        reader.open(book)
        reader.refreshTools()
    }

    static func dismantleUIViewController(_ reader: ReaderController, coordinator: ()) {
        reader.stop()
    }
}
