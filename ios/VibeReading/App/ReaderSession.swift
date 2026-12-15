import SwiftUI

@MainActor @Observable
final class ReaderSession {
    let library: BookLibrary
    @ObservationIgnored weak var controller: ReaderController?
    private(set) var book: Book?
    var page = 0
    var showsSidebar = false
    var busy = false
    var message: String?
    var chapter: Chapter? { book?.chapters.first { $0.pages.contains(page) } }

    init(root: URL = BookLibrary.defaultRoot) {
        library = BookLibrary(root: root)
    }

    func restore() async {
        guard book == nil, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let restored = try await library.current() { activate(restored) }
        } catch { message = "上次的书未能打开，请重新选择 PDF。" }
    }

    func load(_ file: URL?) async {
        guard let file, !busy else { return }
        busy = true
        defer { busy = false }
        do { activate(try await library.importPDF(from: file)) }
        catch is CancellationError { }
        catch { message = (error as? LibraryError)?.errorDescription ?? "无法读取文件，请检查下载状态或访问权限。" }
    }

    private func activate(_ next: Book) {
        guard book?.id != next.id else { return }
        page = 0
        showsSidebar = false
        book = next
    }
}
