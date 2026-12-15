import SwiftUI
import PDFKit

struct PDFReader: UIViewControllerRepresentable {
    let book: Book
    let session: ReaderSession

    func makeUIViewController(context: Context) -> ReaderController {
        let controller = ReaderController(session: session)
        session.controller = controller
        return controller
    }

    func updateUIViewController(_ reader: ReaderController, context: Context) {
        reader.loadViewIfNeeded()
        reader.open(book)
        reader.refreshTools()
    }

    static func dismantleUIViewController(_ reader: ReaderController, coordinator: ()) {
        reader.stop()
    }
}
