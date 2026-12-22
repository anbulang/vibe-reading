import SwiftUI
import PDFKit

/// 由窗口持有，书库和编辑页切换时，仍有原画布可以接收抬笔后的最终数据。
/// 会话只弱引用控制器；删除正在读的书时释放这里的强引用。
@MainActor
final class PDFReaderHost {
    private var reader: ReaderController?

    func connect(_ session: ReaderSession) -> ReaderController {
        let controller = session.controller ?? ReaderController(session: session)
        reader = controller
        session.controller = controller
        controller.resume()
        return controller
    }

    func clear() {
        reader?.stop()
        reader = nil
    }
}

struct PDFReader: UIViewControllerRepresentable {
    let book: Book
    let session: ReaderSession
    let host: PDFReaderHost
    let sidebarInsets: UIEdgeInsets

    func makeUIViewController(context: Context) -> ReaderController {
        host.connect(session)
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
