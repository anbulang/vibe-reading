#if DEBUG
import PDFKit
import PencilKit

/// 只有带显式参数的调试进程才会走这里。每次 fresh 都新建独立目录，绝不重置用户书库。
@MainActor
struct DebugFixture {
    let root: URL
    let fresh: Bool
    private var map = false
    private var cloud: (key: Bool, hold: Bool, failOnce: Bool)?
    var hasDelayedReply: Bool { fresh && ProcessInfo.processInfo.arguments.contains("-vr-chat-history") }

    func deliverReply(_ session: ReaderSession, card: ReadingCard) {
        guard hasDelayedReply, session.library.root == root, let id = card.conversation.pendingID else { return }
        let request = ExplanationRequest(bookID: card.source.page.bookID, cardID: card.id, requestID: id,
                                         quote: card.source.title, question: card.conversation.messages.last?.text)
        session.receive(request, reply: "刚收到的章节说明。这个例子中，每一次都向前移动一个词元。")
    }

    // 连续快速滑动会把原来的文字送出视口。只在自制等高页上用阅读位置核对跨页位移。
    static func scrollMarker(_ session: ReaderSession) -> String {
        guard current?.fresh == true, ProcessInfo.processInfo.arguments.contains("-vr-scroll-marker"),
              let position = session.record.position else { return "" }
        let distance = CGFloat(position.pageIndex + 1) * 792 - position.pagePoint.y
        return "sample.scroll.\(Int(distance.rounded()))"
    }

    static let current = open(arguments: ProcessInfo.processInfo.arguments, defaults: .standard)

    static func open(arguments args: [String], defaults: UserDefaults) -> DebugFixture? {
        let map = args.contains("-vr-map")
        if !map && args.contains("-vr-cloud") {
            // 只用临时样书，不读取或改写任何续读标识。
            let root = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)/Books", directoryHint: .isDirectory)
            return DebugFixture(root: root, fresh: true, cloud: (!args.contains("-vr-no-key"),
                                                                  args.contains("-vr-hold-reply"),
                                                                  args.contains("-vr-fail-once")))
        }
        guard let index = args.firstIndex(of: "-vr-fixture"), args.indices.contains(index + 1),
              ["fresh", "resume"].contains(args[index + 1]) else {
            // 脑图样例参数不完整也不能回落到真实书库或真实服务。
            guard map else { return nil }
            let root = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)/Books", directoryHint: .isDirectory)
            return DebugFixture(root: root, fresh: false)
        }
        let mode = args[index + 1]
        // 自动化频繁新建和重开样书，不能覆盖机主实笔走查的上次打开记录。
        let prefix = map ? "vr.fixture.map" : "vr.fixture"
        let key = prefix + (args.contains("-vr-automation") ? ".automationID" : ".currentID")
        let recent = defaults.string(forKey: key).flatMap(UUID.init(uuidString:))
        let id = mode == "fresh" ? UUID() : (recent ?? UUID())
        if mode == "fresh" { defaults.set(id.uuidString, forKey: key) }
        let root = URL.cachesDirectory.appending(path: "ReaderJourney/\(id.uuidString)/Books", directoryHint: .isDirectory)
        return DebugFixture(root: root, fresh: mode == "fresh", map: map,
                            cloud: map ? (true, false, false) : nil)
    }

    /// 仅在独立样书的显式测试中合成两笔和圈线，后续走正常的预览和保存界面。
    func sampleLoop(_ session: ReaderSession) {
        guard fresh, session.library.root == root, ProcessInfo.processInfo.arguments.contains("-vr-loop"),
              let book = session.book, session.tools.current == .lasso else { return }
        let strokes = [36.0, 68.0].map { y in
            let points = [32.0, 52.0, 74.0].enumerated().map { index, x in
                PKStrokePoint(location: CGPoint(x: x, y: y + Double(index) * 4), timeOffset: Double(index) / 30,
                              size: .init(width: 3, height: 3), opacity: 1, force: 0.5, azimuth: 0, altitude: 1)
            }
            return PKStroke(ink: .init(.pen, color: .systemBlue), path: .init(controlPoints: points, creationDate: .now))
        }
        session.attachmentAnchor = CGRect(x: 160, y: 200, width: 90, height: 90)
        session.finishLoop(drawing: PKDrawing(strokes: strokes),
                           polygon: [.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)],
                           page: PageKey(bookID: book.id, index: session.page),
                           geometry: PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 612, height: 792),
                                                  rotation: 0))
    }

    /// 只解析隔离演练的 user JSON。原卡对话没有 supplements 字段，仍走原卡的示例回答。
    static func organizationReply(_ request: URLRequest, map: Bool = false) throws -> Data? {
        typealias JSON = [String: Any]
        guard let bytes = request.httpBody,
              let payload = try JSONSerialization.jsonObject(with: bytes) as? JSON,
              let messages = payload["messages"] as? [[String: String]],
              let user = messages.last, user["role"] == "user", let content = user["content"],
              let input = try JSONSerialization.jsonObject(with: Data(content.utf8)) as? JSON,
              let supplements = input["supplements"] as? Bool,
              let sources = input["sources"] as? [JSON] else { return nil }
        var items: [JSON] = []
        if let source = sources.first(where: { $0["card"] is Int }),
           let id = source["id"] as? Int, let text = source["text"] as? String {
            items.append(["kind": "summary", "title": "示例整理 · 本章标记",
                          "summary": "从这条材料回顾本章的训练样例。“\(text)”", "sources": [id]])
        }
        if supplements, let passage = sources.first(where: { $0["kind"] as? String == "passage" }),
           let id = passage["id"] as? Int, let text = passage["text"] as? String {
            items.append(["kind": "supplement", "title": "示例补充 · 原文线索",
                          "summary": "还可以对照这一句理解样例。“\(text)”", "sources": [id]])
        }
        var response: JSON = ["items": items]
        if map {
            let marks = sources.filter { $0["kind"] as? String == "mark" }
            if let start = marks.first, let from = start["id"] as? Int, let section = start["section"] as? Int,
               let end = marks.first(where: { $0["section"] as? Int != section }), let to = end["id"] as? Int {
                response["relations"] = [["from": from, "to": to, "kind": "support",
                                          "reason": "两页样例都将目标向后错开一个词元。"]]
            }
        }
        let result = try JSONSerialization.data(withJSONObject: response)
        let message = ["role": "assistant", "content": String(decoding: result, as: UTF8.self)]
        return try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": message]]])
    }

    func makeSession() -> ReaderSession {
        if let cloud {
            var failOnce = cloud.failOnce
            let settings = CloudSettings { request in
                if cloud.hold { try await Task.sleep(for: .seconds(60)) }
                if failOnce {
                    failOnce = false
                    throw CloudError.timeout
                }
                if let result = try Self.organizationReply(request, map: map) { return (result, 200) }
                let reply = #"""
                {"choices":[{"finish_reason":"stop","message":{"role":"assistant",
                "content":"{\"type\":\"explanation\",\"text\":\"每个输入都与下一个词元配对。\",\"sources\":[1]}"}}]}
                """#
                return (Data(reply.utf8), 200)
            }
            try? settings.save(root: "https://books.invalid", model: "sample", key: cloud.key ? "synthetic" : nil)
            return ReaderSession(root: root, cloudSettings: settings)
        }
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
            if map {
                try await prepareMap(session)
                return
            }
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
            // 预置卡来自样书，首次保存提示留给测试里的真实选文。
            let id = session.record.cards.upsert(anchor, action: .mark(.yellow))
            if cloud != nil, args.contains("-vr-interrupted-local") {
                session.record.cards.update(id) { card in
                    card.conversation.pendingQuote = anchor.quote
                    card.conversation.interrupt()
                    card.conversation.draft = "123"
                }
            } else if hasDelayedReply {
                session.record.cards.update(id) { card in
                    for n in 1...14 {
                        card.conversation.append(.assistant, text: "历史解答 \(n) · 每个位置都要预测下一个词元。", quote: anchor.quote)
                        card.conversation.append(.reader, text: "问题 \(n) · 下一行怎么变化？", quote: anchor.quote)
                    }
                    card.conversation.pendingID = UUID()
                    card.conversation.pendingQuote = anchor.quote
                }
            }
            session.changed(immediate: true)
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

    private func prepareMap(_ session: ReaderSession) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.deletingLastPathComponent().appending(path: "脑图练习.pdf")
        try SamplePDF.make(pages: 5, map: true).write(to: url, options: .atomic)
        await session.load(url)
        guard let book = session.book, let chapter = book.chapters.first,
              let pdf = PDFDocument(url: book.url) else { throw LibraryError.damaged }
        let selections = pdf.findString("The targets are shifted by one token.", withOptions: [])
        func anchor(page: Int) throws -> TextAnchor {
            guard let match = selections.first(where: { $0.pages.first.map { pdf.index(for: $0) } == page }),
                  let value = SelectionController().anchor(from: match, in: pdf, bookID: book.id),
                  !value.needsReview else { throw LibraryError.damaged }
            return value
        }
        let first = try anchor(page: 0), second = try anchor(page: 1)
        let copy = try await mapInk(session, page: second.page)
        session.showsSidebar = true
        let id = session.record.cards.upsert(first, action: .mark(.yellow))
        _ = session.record.cards.upsert(second, action: .mark(.green))
        session.record.cards.update(id) { card in
            card.note = "看看第二页的彩色箭头"
            card.attachments = [copy]
            card.conversation.append(.assistant, text: "这条旧回答针对整行输入。", quote: "Input")
            for n in 1...14 {
                card.conversation.append(.reader, text: "第 \(n) 组的目标怎么找？", quote: first.quote)
                card.conversation.append(.assistant, text: "第 \(n) 组也看下一个词元。", quote: first.quote)
            }
            card.conversation.append(.reader, text: "最后一个词元怎么办？", quote: first.quote)
            card.conversation.draft = "下一次再问步长"
        }
        session.changed(immediate: true)
        await session.flush()
        try session.cloudSettings.enableOrganization()
        await session.organize(chapter, manual: true)?.value
        guard session.organization.archive?.record(for: chapter.pages)?.latest.relations.count == 1
        else { throw LibraryError.damaged }
    }

    private func mapInk(_ session: ReaderSession, page: PageKey) async throws -> InkAttachment {
        let geometry = PageGeometry(canvasToPage: .init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 792),
                                    crop: CGRect(x: 0, y: 0, width: 612, height: 792), rotation: 0)
        func stroke(_ color: UIColor, _ points: [CGPoint]) -> PKStroke {
            let path = points.enumerated().map { i, point in
                PKStrokePoint(location: point, timeOffset: Double(i) / 30, size: .init(width: 4, height: 4),
                              opacity: 1, force: 0.5, azimuth: 0, altitude: 1)
            }
            return PKStroke(ink: .init(.pen, color: color), path: .init(controlPoints: path, creationDate: .now))
        }
        let drawing = PKDrawing(strokes: [
            stroke(.systemBlue, [.init(x: 385, y: 296), .init(x: 420, y: 310), .init(x: 450, y: 340)]),
            stroke(.systemOrange, [.init(x: 448, y: 319), .init(x: 450, y: 340), .init(x: 428, y: 338)])
        ])
        let ink = InkPage(revision: 1, geometry: geometry, drawingData: drawing.dataRepresentation())
        guard try await session.store.saveInk(ink, for: page) else { throw LibraryError.unsaved }
        var copy = try InkAttachment.copy(from: drawing, indices: IndexSet(0..<2), page: page, geometry: geometry)
        copy.recognizedText = "向后一个词元"
        return copy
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
