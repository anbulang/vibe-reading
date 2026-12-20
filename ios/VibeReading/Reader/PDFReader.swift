import SwiftUI
import PDFKit

struct PDFReader: UIViewControllerRepresentable {
    let book: Book
    let session: ReaderSession
    let sidebarInsets: UIEdgeInsets

    func makeUIViewController(context: Context) -> ReaderController {
        let controller = ReaderController(session: session)
        session.controller = controller
        return controller
    }

    func updateUIViewController(_ reader: ReaderController, context: Context) {
        reader.loadViewIfNeeded()
        if reader.sidebarInsets != sidebarInsets {
            let menu = reader.selection.menuForLayout
            reader.selection.cancel()
            reader.sidebarInsets = sidebarInsets
            reader.selection.restoreMenu(menu)
        }
        reader.open(book)
        reader.refreshTools()
    }

    static func dismantleUIViewController(_ reader: ReaderController, coordinator: ()) {
        reader.stop()
    }
}
