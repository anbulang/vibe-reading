import SwiftUI

@MainActor @Observable
final class ReaderSession {
    let library: BookLibrary
    @ObservationIgnored weak var controller: ReaderController?
    private(set) var book: Book?
    var page = 0
    var tools = ToolState()
    let ink = InkSession()
    var showsSidebar = false
    var lastDrawn: PageKey?
    var toast: String?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    var busy = false
    var message: String?
    var chapter: Chapter? { book?.chapters.first { $0.pages.contains(page) } }

    init(root: URL = BookLibrary.defaultRoot) {
        library = BookLibrary(root: root)
    }

    func notice(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.toast = nil }
        }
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
        tools = ToolState()
        lastDrawn = nil
        showsSidebar = false
        book = next
    }
}
