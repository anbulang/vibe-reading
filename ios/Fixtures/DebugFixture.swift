#if DEBUG
import PDFKit

/// 只有带显式参数的调试进程才会走这里。每次 fresh 都新建独立目录，绝不重置用户书库。
@MainActor
struct DebugFixture {
    let root: URL
    let fresh: Bool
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

    func makeSession() -> ReaderSession {
        guard fresh, ProcessInfo.processInfo.arguments.contains("-vr-fail-draft-once") else {
            return ReaderSession(root: root)
        }
        // 只在本次隔离样书第一次写入非空草稿时模拟磁盘已满，重试仍走真实文件写入。
        let failed = root.deletingLastPathComponent().appending(path: "draft-write-failed")
        return ReaderSession(root: root) { data, file in
            if file.lastPathComponent == "reader.json", !FileManager.default.fileExists(atPath: failed.path),
               let record = try? JSONDecoder().decode(ReaderRecord.self, from: data),
               record.cards.items.contains(where: { !$0.conversation.draft.isEmpty }) {
                try Data().write(to: failed)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try AtomicFiles.write(data, to: file)
        }
    }

    func prepare(_ session: ReaderSession) async {
        guard session.book == nil, session.library.root == root else { return }
        if !fresh { await session.restore(); return }
        do {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-vr-empty-library") { return }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let libraryDemo = args.contains("-vr-library")
            if libraryDemo { try await prepareSecondBook(session, args: args) }
            let source = root.deletingLastPathComponent().appending(path: libraryDemo ? "滑动窗口.pdf" : "sample.pdf")
            try SamplePDF.make(pages: 5).write(to: source, options: .atomic)
            await session.load(source)
            guard let book = session.book, let doc = PDFDocument(url: book.url),
                  let text = doc.findString("The targets are shifted by one token.", withOptions: []).first,
                  let anchor = SelectionController().anchor(from: text, in: doc, bookID: book.id) else {
                throw LibraryError.damaged
            }
            session.showsSidebar = true
            session.apply(.mark(.yellow), to: anchor)
            if ProcessInfo.processInfo.arguments.contains("-vr-prior-highlights"),
               let original = session.chapterItems.first {
                // 先保存首卡位置，再在前后插入长短不同的选段。另测首卡滚出 32 点的情形。
                let inset = args.contains("-vr-inset-card")
                session.rememberList(top: original.id, offset: inset ? 32 : 0)
                if inset { session.focus(on: original.id) }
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

    private func prepareSecondBook(_ session: ReaderSession, args: [String]) async throws {
        let file = root.deletingLastPathComponent().appending(path: "第二本样书.pdf")
        try SamplePDF.make(pages: 4).write(to: file, options: .atomic)
        let second = try await session.library.importPDF(from: file)
        var record = ReaderRecord()
        record.revision = 1
        if args.contains("-vr-prior-highlights") {
            // 两本书的首章都在前两页，侧栏均打开。换书时应按书籍身份恢复不同的列表位置。
            guard let doc = PDFDocument(url: second.url),
                  let text = doc.findString("A window moves along a sequence of tokens.", withOptions: []).first,
                  let anchor = SelectionController().anchor(from: text, in: doc, bookID: second.id) else {
                throw LibraryError.damaged
            }
            record.showsSidebar = true
            _ = record.cards.upsert(anchor, action: .mark(.green))
        } else {
            record.position = .init(pageIndex: 2, pagePoint: .init(x: 306, y: 792), fitRatio: 1)
        }
        _ = try await session.store.saveRecord(record, for: second.id)
        if args.contains("-vr-missing-copy") {
            let moved = root.deletingLastPathComponent().appending(path: "moved.pdf")
            try FileManager.default.moveItem(at: second.url, to: moved)
        } else if args.contains("-vr-damaged-record") {
            let url = second.url.deletingLastPathComponent().appending(path: "reader.json")
            try Data("invalid fixture".utf8).write(to: url, options: .atomic)
        }
    }
}
#endif
