#if DEBUG
import PDFKit

/// 只有带显式参数的调试进程才会走这里。每次 fresh 都新建独立目录，绝不重置用户书库。
@MainActor
struct DebugFixture {
    let root: URL
    let fresh: Bool

    // 连续快速滑动会把原来的文字送出视口。只在自制等高页上用阅读位置核对跨页位移。
    static func scrollMarker(_ session: ReaderSession) -> String {
        guard current?.fresh == true, ProcessInfo.processInfo.arguments.contains("-vr-scroll-marker"),
              let position = session.record.position else { return "" }
        let distance = CGFloat(position.pageIndex + 1) * 792 - position.pagePoint.y
        return "sample.scroll.\(Int(distance.rounded()))"
    }

    static let current: DebugFixture? = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-vr-fixture"), args.indices.contains(index + 1) else { return nil }
        let mode = args[index + 1]
        guard mode == "fresh" || mode == "resume" else { return nil }
        let key = "vr.fixture.currentID"
        let recent = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:))
        let id = mode == "fresh" ? UUID() : (recent ?? UUID())
        if mode == "fresh" { UserDefaults.standard.set(id.uuidString, forKey: key) }
        let root = URL.cachesDirectory.appending(path: "ReaderJourney/\(id.uuidString)/Books", directoryHint: .isDirectory)
        return DebugFixture(root: root, fresh: mode == "fresh")
    }()

    func prepare(_ session: ReaderSession) async {
        guard session.book == nil, session.library.root == root else { return }
        if !fresh { await session.restore(); return }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let source = root.deletingLastPathComponent().appending(path: "sample.pdf")
            try SamplePDF.make(pages: 5).write(to: source, options: .atomic)
            await session.load(source)
            guard let book = session.book, let doc = PDFDocument(url: book.url),
                  let text = doc.findString("The targets are shifted by one token.", withOptions: []).first,
                  let anchor = SelectionController().anchor(from: text, in: doc, bookID: book.id) else {
                throw LibraryError.damaged
            }
            session.showsSidebar = true
            // 预置卡来自样书，首次保存提示留给测试里的真实选文。
            _ = session.record.cards.upsert(anchor, action: .mark(.yellow))
            session.changed(immediate: true)
            if ProcessInfo.processInfo.arguments.contains("-vr-prior-highlights"),
               let original = session.chapterItems.first {
                // 首卡在原列表顶部。随后在章首和章末加入长短不一的真实选段，原首卡不再位于零偏移。
                session.rememberList(top: original.id, offset: 0)
                let selection = SelectionController()
                for index in 0...1 {
                    guard let page = doc.page(at: index), let text = page.string as NSString? else { continue }
                    let stops = text.range(of: "The targets").location
                    guard stops != NSNotFound else { continue }
                    for start in stride(from: 0, to: stops - 18, by: 12) {
                        guard let portion = page.selection(for: NSRange(location: start, length: stops - start)),
                              let excerpt = selection.anchor(from: portion, in: doc, bookID: book.id) else { continue }
                        _ = session.record.cards.upsert(excerpt, action: .mark(.green))
                    }
                }
                session.changed(immediate: true)
            }
            await session.flush()
        } catch { session.message = "未能建立本地样例。" }
    }
}
#endif
