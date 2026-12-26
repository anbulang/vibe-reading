import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ChapterOrganizationJourneyTests: CloudPDFTestCase {
    private var root: URL { folder.appending(path: "PRIVATE-LIBRARY") }
    private lazy var library = BookLibrary(root: root)
    private lazy var store = ReaderStore(root: root)
    private var record = ReaderRecord()
    private let service = Service()
    private lazy var settings = CloudSettings(storage: service, transport: service.send)

    func testEightSectionRoundTrip() async throws {
        let book = try await importSample()
        let chapter = try XCTUnwrap(book.chapters.first)
        let coordinator = coordinator(for: book)
        try settings.save(root: "https://reader.invalid", model: "sample", key: "TEST-CREDENTIAL")
        let chat = try settings.enable()

        // 原卡授权不能启动章末联网。无标记时仍可从输出找到整章。
        try await crossAndReturn(book, coordinator)
        let blank = try await preview(book)
        let empty = try await blank.sections(cards: record.cards)
        XCTAssertEqual(empty.count, 8)
        XCTAssertFalse(empty.contains(where: \.expanded))
        XCTAssertEqual(coordinator.status(for: chapter), .local)
        XCTAssertTrue(service.requests.isEmpty)

        let mark = try text("Blue follows red", in: book, page: 1)
        let note = record.cards.upsert(mark, action: .mark(.yellow))
        record.cards.update(note) { $0.note = "我先看红章" }
        XCTAssertEqual(record.cards.upsert(mark, action: .mark(.green)), note)
        let discussion = try addDiscussion(book, service: chat.service)
        let history = try XCTUnwrap(record.cards[discussion]?.conversation.messages.map(\.id))
        let outside = try record.cards.upsert(text("OTHER-PAGE", in: book, page: 8), action: .mark(.pink))
        record.cards.update(outside) { $0.note = "OTHER-NOTE" }
        record.position = .init(pageIndex: 8, pagePoint: .init(x: 40, y: 500), fitRatio: 1)
        record.revision += 1
        let saved = try await store.saveRecord(record, for: book.id)
        XCTAssertTrue(saved)
        try await crossAndReturn(book, coordinator)
        let local = try await preview(book)
        XCTAssertEqual(local.edition?.materials.sections.flatMap(\.cards).map(\.id), [note, discussion])
        try settings.enableOrganization()
        try await crossAndReturn(book, coordinator)
        XCTAssertTrue(service.requests.isEmpty, "开启权限后不能补发已整理的个人材料")
        let original = try await collectOneGroup(in: local, coordinator: coordinator)
        let ink = try XCTUnwrap(record.cards.items.first { !$0.attachments.isEmpty })
        let copy = try XCTUnwrap(ink.attachments.first)
        let ids = [note, discussion, ink.id]
        try settings.disable()
        XCTAssertNil(settings.authorization)
        XCTAssertTrue(service.requests.isEmpty)

        try await crossAndReturn(book, coordinator)
        try await crossAndReturn(book, coordinator)
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertEqual(coordinator.status(for: chapter), .ready)
        let organized = try await preview(book)
        let edition = try XCTUnwrap(organized.edition)
        let sections = edition.materials.sections
        XCTAssertEqual(sections.map(\.id), empty.map(\.id))
        XCTAssertEqual(sections.filter(\.expanded).map(\.source.pages), [1..<2, 4..<5, 5..<6])
        XCTAssertEqual(sections.flatMap(\.cards).map(\.id), ids)
        let conversation = try XCTUnwrap(sections.flatMap(\.cards).first { $0.id == discussion })
        XCTAssertEqual(conversation.messages.map(\.id), history)
        XCTAssertEqual(conversation.messages.compactMap(\.correctionOf), [try XCTUnwrap(history.dropFirst().first)])
        XCTAssertEqual(conversation.unansweredIDs, [try XCTUnwrap(history.last)])
        XCTAssertEqual(sections.flatMap(\.cards).flatMap(\.attachmentIDs), [copy.id])
        XCTAssertEqual(edition.items.flatMap(\.cardIDs), ids)
        XCTAssertEqual(edition.items.flatMap(\.messageIDs), history)
        try await checkSources(organized, sections: sections, ids: ids)

        let second = try XCTUnwrap(sections.first { $0.source.pages == 1..<2 })
        try await library.editOrganization(.title(second, "我的印章线索"), in: organized)
        try settings.setSupplementsEnabled(false)
        XCTAssertEqual(organized.visibleItems(cards: record.cards, supplements: settings.supplementsEnabled)
            .map(\.kind), [.summary, .summary, .summary])
        XCTAssertEqual(service.requests.count, 1)
        service.duringSend = { throw CloudError.offline }
        try await crossAndReturn(book, coordinator)
        XCTAssertEqual(coordinator.status(for: chapter), .failed)
        XCTAssertEqual(service.requests.count, 2)

        // 传输期间撤权再开，即使返回有效 JSON 也不能覆盖上一版。
        service.duringSend = { [settings] in
            try settings.disableOrganization()
            try settings.enableOrganization()
        }
        await coordinator.organize(chapter, manual: true)?.value
        let interrupted = try await preview(book)
        XCTAssertEqual(interrupted.record?.status, .retry)
        XCTAssertEqual(interrupted.edition?.items, [])
        XCTAssertEqual(interrupted.record?.previous, edition)
        XCTAssertEqual(service.requests.count, 3)
        service.duringSend = nil

        let resumed = try await restart(book)
        XCTAssertEqual(resumed.status(for: chapter), .failed)
        try await crossAndReturn(book, resumed)
        XCTAssertEqual(service.requests.count, 3, "重启、网络恢复和往返不能替读者重试")
        let first = try XCTUnwrap(resumed.organize(chapter, manual: true))
        let secondTap = try XCTUnwrap(resumed.organize(chapter, manual: true))
        await first.value
        await secondTap.value
        XCTAssertEqual(resumed.status(for: chapter), .ready)
        let reopened = try await restart(book)
        try await crossAndReturn(book, reopened)
        XCTAssertEqual(service.requests.count, 4, "重复点重试只发送一次")
        let current = try await preview(book)
        let latest = try XCTUnwrap(current.edition)
        XCTAssertEqual(latest.materials, edition.materials)
        XCTAssertEqual(latest.items.map(\.kind), [.summary, .summary, .summary])
        XCTAssertEqual(current.record?.previous, edition)
        XCTAssertEqual(current.archive.adjustment(for: second, in: latest.materials)?.title, "我的印章线索")
        var previous = current
        previous.previous = true
        try await checkSources(previous, sections: sections, ids: ids)
        XCTAssertEqual(record.position, .init(pageIndex: 8, pagePoint: .init(x: 40, y: 500), fitRatio: 1))
        XCTAssertEqual(record.cards[discussion]?.conversation.draft, "UNSENT-DRAFT")
        XCTAssertEqual(record.cards[outside]?.note, "OTHER-NOTE")
        XCTAssertEqual(record.cards[ink.id]?.attachments, [copy])
        let persisted = try XCTUnwrap(record.cards[ink.id]?.attachments.first)
        XCTAssertEqual(try PKDrawing(data: persisted.drawingData).strokes.map(\.randomSeed), [50])
        let page = try await store.loadInk(copy.page)
        XCTAssertEqual(page?.drawingData, original)
        let remaining = try await reopened.inkSuggestions(for: chapter)
        XCTAssertEqual(remaining.map(\.copy.recognizedText), ["UNACCEPTED-INK"])
        let unaccepted = try XCTUnwrap(remaining.first?.copy)
        XCTAssertEqual(try PKDrawing(data: unaccepted.drawingData).strokes.map(\.randomSeed), [220])
        let excluded = [book.id, copy.id.uuidString, copy.drawingData.base64EncodedString(),
                        original.base64EncodedString(), "UNSENT-DRAFT", "UNACCEPTED-INK", "RAW-OCR",
                        "OTHER-PAGE", "OTHER-NOTE", "PRIVATE-LIBRARY", "TEST-CREDENTIAL", "%PDF", "RESERVED"]
            + (ids + [outside] + history).map(\.uuidString)
        for (i, request) in service.requests.enumerated() {
            try checkRequest(request, book: book, supplements: i == 0, excluded: excluded)
        }
    }

    private func importSample() async throws -> Book {
        let pdf = try makeBook(lines: [
            "1.1 Light\nThe light reveals the date.",
            "1.2 Stamps\nBlue follows red.\nThe two stamps overlap.",
            "1.3 Ink\nThe ink is dry.",
            "1.4 Ledger\nThe ledger lists two banks.",
            "1.5 Date\nThe east bank returns books on day three.\nDates repeat each month.",
            "1.6 Ribbon\nThe ribbon is green.",
            "1.7 Letter\nThe letter is sealed.",
            "1.8 Return\nReturn the book before dusk.\nRESERVED stays local.",
            "2.1 Morning\nOTHER-PAGE stays outside."
        ], pdfTitle: "Bookshop")
        let file = folder.appending(path: "Bookshop.pdf")
        try FileManager.default.moveItem(at: pdf.url, to: file)
        let imported = try await library.importPDF(from: file)
        var draft = ChapterDraft(book: imported)
        try draft.apply(.update(title: "Rain", firstPage: 1), at: 0)
        try draft.apply(.split(title: "Morning", firstPage: 9), at: 0)
        return try await library.saveChapters(draft, for: imported)
    }

    private func coordinator(for book: Book) -> OrganizationCoordinator {
        OrganizationCoordinator(library: library, store: store, settings: settings, recognize: { copy in
            let strokes = try PKDrawing(data: copy.drawingData).strokes
            switch strokes.map(\.randomSeed) {
            case [50]: return "RAW-OCR"
            case [220]: return "UNACCEPTED-INK"
            default:
                XCTFail("识别输入混入了另一组笔画或漏掉了目标笔画")
                return nil
            }
        }) { [weak self] in
            guard let self else { return nil }
            return .init(book: book, cards: record.cards, readOnly: false)
        }
    }

    private func restart(_ book: Book) async throws -> OrganizationCoordinator {
        library = BookLibrary(root: root)
        store = ReaderStore(root: root)
        settings = CloudSettings(storage: service, transport: service.send)
        let reopened = try await library.open(id: book.id)
        let saved = try await store.loadRecord(book.id)
        record = try XCTUnwrap(saved)
        let next = coordinator(for: reopened)
        try await next.reload()
        return next
    }

    private func crossAndReturn(_ book: Book, _ coordinator: OrganizationCoordinator) async throws {
        var arrival = ChapterArrival()
        XCTAssertNil(arrival.observe(book: book, page: 7, bottomVisible: false, scrolling: false))
        let chapter = try XCTUnwrap(arrival.observe(book: book, page: 8, bottomVisible: false, scrolling: true))
        XCTAssertEqual(chapter.pages, 0..<8)
        await coordinator.organize(chapter, manual: false)?.value
        XCTAssertNil(arrival.observe(book: book, page: 8, bottomVisible: false, scrolling: false))
        XCTAssertNil(arrival.observe(book: book, page: 7, bottomVisible: true, scrolling: true, forward: false))
    }

    private func preview(_ book: Book) async throws -> OrganizationReview {
        let catalog = try await library.organizationCatalog()
        let route = try XCTUnwrap(catalog.single)
        XCTAssertEqual(route.bookID, book.id)
        XCTAssertEqual(route.pages, 0..<8)
        let archive = try await library.organizationArchive(for: route.bookID)
        return OrganizationReview(book: book, archive: archive, pages: route.pages)
    }

    private func addDiscussion(_ book: Book, service: CloudService) throws -> UUID {
        let anchor = try text("The east bank returns books on day three.", in: book, page: 4)
        let origin = CloudOrigin(source: .init(book: book, anchor: anchor), service: service)
        let id = record.cards.upsert(anchor, action: .explain)
        let turns: [(String, String?)] = [
            ("哪天还书？", "初四归还。"), ("再核对一次？", "更正上一条回答：初三归还。"), ("遇到雨天呢？", nil)
        ]
        for (question, answer) in turns {
            var card = try XCTUnwrap(record.cards[id])
            card.conversation.setDraft(question, authorized: origin)
            let request = try XCTUnwrap(card.conversation.startCloud(cardID: id, origin: origin, action: .draft))
            record.cards.update(id) { $0 = card }
            let reply: ConversationReply.Result = answer.map { .answer(.explanation(text: $0, sources: [anchor])) }
                ?? .failure(.interrupted)
            XCTAssertTrue(record.cards.receive(.init(request: request, result: reply)))
        }
        record.cards.update(id) {
            $0.conversation.abandonRetry()
            $0.conversation.setDraft("UNSENT-DRAFT", authorized: origin)
        }
        return id
    }

    private func collectOneGroup(in review: OrganizationReview, coordinator: OrganizationCoordinator) async throws -> Data {
        let strokes = [50, 220].map { y in
            let points = [40, 60, 80].map { x in
                PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(x) / 100,
                              size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
            }
            let path = PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 12345))
            return PKStroke(ink: PKInk(.pen, color: .blue), path: path, randomSeed: UInt32(y))
        }
        let original = PKDrawing(strokes: strokes).dataRepresentation()
        let page = PageKey(bookID: review.book.id, index: 5)
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 700, height: 800), rotation: 0)
        let ink = InkPage(revision: 1, geometry: geometry, drawingData: original)
        let saved = try await store.saveInk(ink, for: page)
        XCTAssertTrue(saved)
        let groups = try await coordinator.inkSuggestions(for: XCTUnwrap(review.chapter))
        XCTAssertEqual(groups.count, 2)
        let candidate = try XCTUnwrap(groups.first { $0.copy.recognizedText == "RAW-OCR" })
        record = try await store.commitReview(review, original: record, change: .ink(candidate, text: "绿色书签", target: nil))
        return original
    }

    private func checkSources(_ review: OrganizationReview, sections: [ChapterMaterials.Section], ids: [UUID]) async throws {
        let preview = try await review.sections(cards: record.cards)
        XCTAssertEqual(preview.flatMap(\.cards).map(\.id), ids)
        let pdf = try XCTUnwrap(PDFDocument(url: review.book.url))
        for (index, section) in sections.enumerated() {
            let heading = try XCTUnwrap(section.source.heading)
            XCTAssertEqual(heading.page.index, index)
            XCTAssertTrue(heading.canLocate(in: pdf, bookID: review.book.id))
            let destination = try await review.destination(.section(section.source), cards: record.cards)
            XCTAssertEqual(destination, .source(.text(heading)))
        }
        for id in ids {
            let card = try XCTUnwrap(record.cards[id])
            let destination = try await review.destination(.card(card), cards: record.cards)
            XCTAssertEqual(destination, .card(id, card.source))
        }
        let extra = try XCTUnwrap(review.edition?.items.first { $0.kind == .supplement })
        let section = try XCTUnwrap(sections.first)
        let anchor = try text("The light reveals the date.", in: review.book)
        XCTAssertEqual(extra.sectionID, section.id)
        XCTAssertEqual(extra.anchors, [anchor])
        let destination = try await review.destination(.passage(section.source, anchor), cards: record.cards)
        XCTAssertEqual(destination, .source(.text(anchor)))
    }
}

private extension ChapterOrganizationJourneyTests {
    struct Input: Decodable {
        struct Source: Decodable {
            let id: Int
            let kind: String
            let section: Int
            let card: Int?
            let text: String
            let replyTo: Int?
            let correctionOf: Int?
        }

        let title: String
        let chapter: String
        let author: String
        let sections: [Int: String]
        let supplements: Bool
        let sources: [Source]

        init(request: URLRequest) throws {
            let data = try XCTUnwrap(request.httpBody)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            let content = try XCTUnwrap(messages.first { $0["role"] == "user" }?["content"])
            self = try JSONDecoder().decode(Input.self, from: Data(content.utf8))
        }
    }

    @MainActor
    final class Service: CloudStorage {
        var preferences: Data?
        var credential: Data?
        func readCredential() throws -> Data? { credential }
        func writeCredential(_ data: Data?) throws { credential = data }

        var requests: [URLRequest] = []
        var duringSend: (() throws -> Void)?

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            requests.append(request)
            try duringSend?()
            let input = try Input(request: request)
            var items: [[String: Any]] = []
            for (section, title) in [(2, "印章"), (5, "日期"), (6, "书签")] {
                let refs = input.sources.filter { $0.section == section && $0.kind != "passage" }
                items.append(["kind": "summary", "title": title, "summary": "读者关注了\(title)。", "sources": refs.map(\.id)])
            }
            if input.supplements {
                let first = try XCTUnwrap(input.sources.first { $0.kind == "passage" && $0.section == 1 })
                items.append(["kind": "supplement", "title": "灯光", "summary": "灯光照出日期。", "sources": [first.id]])
            }
            let content = try JSONSerialization.data(withJSONObject: ["items": items])
            let message = ["role": "assistant", "content": String(decoding: content, as: UTF8.self)]
            return (try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": "stop", "message": message]]
            ]), 200)
        }
    }

    func checkRequest(_ request: URLRequest, book: Book, supplements: Bool, excluded: [String]) throws {
        XCTAssertEqual(request.url?.host, "reader.invalid")
        let input = try Input(request: request)
        XCTAssertEqual(input.title, "Bookshop")
        XCTAssertEqual(input.chapter, "Rain")
        XCTAssertEqual(input.sections.keys.sorted(), supplements ? Array(1...8) : [2, 5, 6])
        XCTAssertEqual(input.author, "Lin")
        XCTAssertEqual(input.supplements, supplements)
        let personal = input.sources.filter { $0.kind != "passage" }
        XCTAssertEqual(personal.map(\.section), [2, 2, 5, 5, 5, 5, 5, 5, 6])
        XCTAssertEqual(personal.compactMap(\.card), [1, 1, 2, 2, 2, 2, 2, 2, 3])
        XCTAssertEqual(personal.map(\.kind), ["mark", "note", "mark", "question", "answer",
                                             "question", "answer", "question", "ink"])
        XCTAssertEqual(personal.map(\.text), ["Blue follows red", "我先看红章", "The east bank returns books on day three.",
                                            "哪天还书？", "初四归还。", "再核对一次？", "更正上一条回答：初三归还。", "遇到雨天呢？", "绿色书签"])
        let questions = personal.filter { $0.kind == "question" }
        let answers = personal.filter { $0.kind == "answer" }
        XCTAssertEqual(answers.compactMap(\.replyTo), questions.prefix(2).map(\.id))
        XCTAssertEqual(answers.last?.correctionOf, try XCTUnwrap(answers.first).id)
        let passages = input.sources.filter { $0.kind == "passage" }
        XCTAssertEqual(passages.map(\.section), supplements ? Array(1...8) : [])
        XCTAssertTrue(passages.allSatisfy { $0.card == nil })
        let expected = [
            "The light reveals the date.", "The two stamps overlap.", "The ink is dry.",
            "The ledger lists two banks.", "Dates repeat each month.", "The ribbon is green.",
            "The letter is sealed.", "Return the book before dusk."
        ]
        XCTAssertEqual(passages.map(\.text), supplements ? expected : [])
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        for (page, passage) in passages.enumerated() {
            let original = try text(passage.text, in: book, page: page)
            XCTAssertTrue(original.canLocate(in: pdf, bookID: book.id), "第 \(page + 1) 节")
        }
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            .replacingOccurrences(of: "\\", with: "")
        for sentinel in excluded {
            XCTAssertFalse(body.localizedCaseInsensitiveContains(sentinel), "请求含不应外发的材料")
        }
    }
}
