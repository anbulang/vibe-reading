import PencilKit
import XCTest
@testable import VibeReading

@MainActor
final class ChapterMapJourneyTests: CloudPDFTestCase {
    private var root: URL { folder.appending(path: "PRIVATE-LIBRARY") }
    private lazy var library = BookLibrary(root: root)
    private lazy var store = ReaderStore(root: root)
    private var record = ReaderRecord()
    private let service = Service()
    private lazy var settings = CloudSettings(transport: service.send)

    func testMapSurvivesTwoEditionsWithoutDuplicatingCards() async throws {
        var book = try await sample()
        let chapter = try XCTUnwrap(book.chapters.first)
        try settings.setSupplementsEnabled(false)
        var organizer = coordinator(book)
        await organizer.organize(chapter, manual: true)?.value
        let blank = try await snapshot(book).chapterMap(supplements: false)
        XCTAssertEqual(blank.sections.count, 8)
        XCTAssertFalse(blank.sections.contains(where: \.expanded))
        XCTAssertTrue(blank.cards.isEmpty)
        XCTAssertTrue(service.inputs.isEmpty)

        let first = try text("River", in: book)
        let second = try text("River", in: book, options: .backwards)
        let remote = try text("River", in: book, page: 4)
        let a = record.cards.upsert(first, action: .mark(.yellow))
        let b = record.cards.upsert(second, action: .mark(.blue))
        let c = record.cards.upsert(remote, action: .mark(.green))
        let tide = try text("Tide", in: book, page: 6)
        let d = record.cards.upsert(tide, action: .mark(.pink))
        _ = try record.cards.upsert(text("OTHER-CHAPTER", in: book, page: 8), action: .mark(.blue))
        let copy = try await draw(in: book)
        record.cards.update(a) { card in
            card.conversation.append(.assistant, text: "LOCAL_REPLY_731 旧回答只对应上次选段。", quote: "Old river")
            for n in 1...14 {
                card.conversation.append(.reader, text: "LOCAL_QUESTION_731 问题 \(n)", quote: first.quote)
                card.conversation.append(.assistant, text: "LOCAL_EXAMPLE_731 河口有潮汐 \(n)", quote: first.quote)
            }
            card.conversation.append(.reader, text: "更正上一条回答：LOCAL_CORRECTION_731 上游呢？", quote: first.quote)
            card.conversation.draft = "LOCAL_UNSENT_731"
            card.attachments = [copy]
            card.note = "蓝色河道"
        }
        // 同时提供一轮当前服务、有原文依据的问答，与不能外发的本机历史作对照。
        try settings.save(root: "https://reader.invalid", model: "sample", key: "PRIVATE-KEY")
        let origin = try CloudOrigin(source: .init(book: book, anchor: tide), service: settings.enable().service)
        var card = try XCTUnwrap(record.cards[d])
        card.conversation.setDraft("谁推动船？", authorized: origin)
        let request = try XCTUnwrap(card.conversation.startCloud(cardID: d, origin: origin, action: .draft))
        record.cards.update(d) { $0 = card }
        let answer = CloudAnswer.explanation(text: "潮水推动小船。", sources: [tide])
        XCTAssertTrue(record.cards.receive(.init(request: request, result: .answer(answer))))
        try settings.disable()
        record.position = .init(pageIndex: 8, pagePoint: .init(x: 40, y: 520), fitRatio: 1)
        try await save(book)
        let saved = record
        try settings.enableOrganization()
        await organizer.organize(chapter, manual: true)?.value
        let start = try await snapshot(book)
        let edition = try XCTUnwrap(start.review.edition)
        let map = start.chapterMap(supplements: false)
        XCTAssertEqual(map.sections.map(\.id), blank.sections.map(\.id))
        XCTAssertEqual(map.sections.filter(\.expanded).map(\.source.pages), [0..<1, 4..<5, 6..<7])
        XCTAssertEqual(map.cards.map(\.id), [a, b, c, d])
        let rows = try XCTUnwrap(map[a]).dialogue()
        XCTAssertEqual(rows.count, 30)
        XCTAssertEqual(rows.first?.message.needsReview, true)
        XCTAssertEqual(rows.last?.corrects, 29)
        XCTAssertEqual(rows.last?.unanswered, true)
        XCTAssertEqual(map[a]?.original.conversation.draft, "")
        let tideSummary = try XCTUnwrap(map.summaries.first { $0.original.anchors == [tide] })
        XCTAssertEqual(map[d]?.dialogue(citing: tideSummary.original).map(\.text), ["谁推动船？", "潮水推动小船。"])
        let uncollected = try await organizer.inkSuggestions(for: chapter)
        XCTAssertEqual(uncollected.map(\.copy.recognizedText), ["未采纳-LOCAL_INK_731"])
        let ai = try XCTUnwrap(map.relations.first)
        XCTAssertEqual(ai.origin, .suggested)
        XCTAssertEqual(ai.suggestion?.from.anchor, first)
        XCTAssertEqual(ai.suggestion?.to.anchor, remote)
        let summary = try XCTUnwrap(map.summaries.first { $0.original.anchors == [first] })
        XCTAssertEqual(summary.original.cardIDs, [a])
        let offset = CGSize(width: 75, height: -45)
        let target = try XCTUnwrap(map[c]?.groupID)
        let sent = service.inputs
        XCTAssertEqual(sent.count, 1)
        try await edit(.accept(ai.id), start)
        try await edit(.decide(summary.id, .revised("我的修订")), start)
        let personal = try XCTUnwrap(map.summaries.first { $0.original.personalSources != nil })
        try await edit(.decide(personal.id, .revised("旧手写的修订")), start)
        try await edit(.offset(.card(b), offset), start)
        try await edit(.assign(b, to: target), start)
        try await edit(.expanded(.group(target), false), start)
        let folded = try await snapshot(book)
        let foldedMap = folded.chapterMap(supplements: false)
        XCTAssertEqual(foldedMap.groups.first { $0.id == target }?.expanded, false)
        var display = OrganizationOutputState()
        let token = display.begin()
        display.receive(folded, for: token)
        for (kind, end) in [(OrganizationRelation.Kind.contrast, c), (.example, a)] {
            var draft = ChapterMapDraft(.connect(b), map: foldedMap, generation: token)
            draft.kind = kind
            draft.destination = end
            try await edit(XCTUnwrap(draft.change(in: display)), folded)
        }

        library = BookLibrary(root: root)
        store = ReaderStore(root: root)
        book = try await library.open(id: book.id)
        let disk = try await store.loadRecord(book.id)
        record = try XCTUnwrap(disk)
        XCTAssertEqual(record.cards, saved.cards)
        XCTAssertEqual(record.position, saved.position)
        XCTAssertEqual(record.revision, saved.revision)
        organizer = coordinator(book)
        try await organizer.reload()
        let reopened = try await snapshot(book)
        XCTAssertEqual(reopened.review.edition, edition)
        let restored = ChapterMapReview(reopened.chapterMap(supplements: false))
        XCTAssertEqual(restored.pageOrdinals[a], 1)
        XCTAssertEqual(restored.pageOrdinals[b], 2)
        XCTAssertFalse(restored.canConnect(.contrast, from: c, to: b))
        XCTAssertTrue(restored.canConnect(.example, from: a, to: b))
        try await checkEndpoints(reopened, anchors: [a: first, b: second, c: remote], copy: copy)
        await organizer.organize(chapter, manual: false)?.value
        XCTAssertEqual(service.inputs, sent, "重开、移组和连线不能引起自动重发")
        await organizer.organize(chapter, manual: true)?.value
        XCTAssertEqual(service.inputs, sent + sent, "同一批材料重整不能夹带本机布局")
        let repeated = try await snapshot(book)
        let previous = try XCTUnwrap(repeated.review.edition)
        XCTAssertEqual(previous.version, edition.version)
        XCTAssertNotEqual(previous.resultID, edition.resultID)

        record.cards.update(a) {
            $0.note = "绿色河道"
            $0.attachments[0].recognizedText = "修正的手写"
        }
        try await save(book)
        service.offline = true
        await organizer.organize(chapter, manual: true)?.value
        XCTAssertEqual(organizer.status(for: chapter), .failed)
        let failed = try await snapshot(book)
        XCTAssertEqual(failed.review.record?.previous, previous)
        XCTAssertEqual(failed.chapterMap(supplements: false)[b]?.groupID, target)
        service.offline = false
        await organizer.organize(chapter, manual: true)?.value
        let latest = try await snapshot(book)
        XCTAssertEqual(latest.review.record?.previous, previous)
        XCTAssertNotEqual(latest.review.edition?.version, previous.version)
        XCTAssertEqual(latest.review.edition?.enhanced, true)
        let updated = latest.chapterMap(supplements: false)
        let retained = try XCTUnwrap(updated.summaries.first { $0.id == personal.id })
        XCTAssertTrue(retained.needsReview)
        XCTAssertEqual(retained.text, "旧手写的修订")
        let fresh = try XCTUnwrap(updated.summaries.first { $0.id != personal.id && $0.original.personalSources != nil })
        XCTAssertNil(fresh.decision)
        XCTAssertFalse(fresh.needsReview)
        let history = try await snapshot(book, previous: true)
        XCTAssertFalse(history.editable)
        XCTAssertEqual(history.review.edition, previous)
        XCTAssertTrue(history.chapterMap(supplements: false).offsets.isEmpty)
        for shown in [reopened, repeated, failed, latest] {
            let view = shown.chapterMap(supplements: false)
            XCTAssertEqual(view.cards.map(\.id), [a, b, c, d])
            XCTAssertEqual(view.groups.flatMap(\.cardIDs).count, 4)
            XCTAssertEqual(Set(view.groups.flatMap(\.cardIDs)), [a, b, c, d])
            XCTAssertEqual(view.offsets[.card(b)], offset)
            XCTAssertEqual(view[b]?.groupID, target)
            XCTAssertEqual(view.groups.first { $0.id == target }?.expanded, false)
            XCTAssertEqual(view[b]?.section, map[a]?.section)
            XCTAssertEqual(view.summaries.filter { $0.id == summary.id }.compactMap(\.text), ["我的修订"])
            XCTAssertEqual(view[a]?.dialogue().last?.unanswered, true)
            XCTAssertEqual(view.relations.filter { $0.origin == .accepted }.map(\.id), [ai.id])
            XCTAssertEqual(view.relations.filter { $0.origin == .manual }.count, 2)
        }
        let changed = try XCTUnwrap(record.cards[a]?.attachments.first)
        try await checkEndpoints(latest, anchors: [a: first, b: second, c: remote], copy: changed)
        do {
            _ = try await latest.review.destination(.attachment(XCTUnwrap(saved.cards[a]), copy), cards: record.cards)
            XCTFail("不能沿用旧手写副本")
        } catch OrganizationStoreError.outdated {}
        XCTAssertEqual(service.inputs.count, 4)
        XCTAssertEqual(service.inputs.suffix(2).first, service.inputs.last)
        XCTAssertEqual(service.httpBodies.count, service.inputs.count)
        for (index, input) in service.inputs.enumerated() {
            let body = String(decoding: input, as: UTF8.self)
            XCTAssertTrue(body.contains(index < 2 ? "蓝色河道" : "绿色河道"))
            XCTAssertTrue(body.contains(index < 2 ? "潮汐手写" : "修正的手写"))
            let request = try XCTUnwrap(service.httpBodies.dropFirst(index).first)
            // 用户材料是嵌套的 JSON 字符串。去掉转义符，避免 base64 里的斜杠绕过断言。
            let envelope = String(decoding: request, as: UTF8.self).replacingOccurrences(of: "\\", with: "")
            let secrets = ["LOCAL_REPLY_731", "LOCAL_QUESTION_731", "LOCAL_EXAMPLE_731", "LOCAL_CORRECTION_731",
                           "LOCAL_UNSENT_731", "旧手写的修订", "未采纳-LOCAL_INK_731", "OTHER-CHAPTER", "PRIVATE-KEY", "PRIVATE-LIBRARY",
                           "我的修订", "RESERVED", book.id, copy.id.uuidString, copy.drawingData.base64EncodedString()]
                + record.cards.items.map { $0.id.uuidString }
            for secret in secrets {
                XCTAssertFalse(body.contains(secret), secret)
                XCTAssertFalse(envelope.contains(secret), "完整请求体含本机材料 \(secret)")
            }
        }
        let final = try await store.loadRecord(book.id)
        XCTAssertEqual(final?.cards, record.cards)
        XCTAssertEqual(final?.revision, record.revision)
        XCTAssertEqual(final?.position, saved.position)
        XCTAssertEqual(final?.cards[a]?.conversation, saved.cards[a]?.conversation)
    }

    private func sample() async throws -> Book {
        let pdf = try makeBook(lines: [
            "1.1 Source\nRiver meets River near the bridge.", "1.2 Weather\nThe day is cold.",
            "1.3 Hills\nClouds gather.", "1.4 Bridge\nA stone bridge crosses the valley.",
            "1.5 Mouth\nRiver reaches the sea.", "1.6 Wind\nWind changes direction.",
            "1.7 Waves\nTide moves the boat.", "1.8 Night\nRESERVED stays here.",
            "2.1 Morning\nOTHER-CHAPTER stays outside."
        ], pdfTitle: "Atlas")
        let imported = try await library.importPDF(from: pdf.url)
        var draft = ChapterDraft(book: imported)
        try draft.apply(.update(title: "Water", firstPage: 1), at: 0)
        try draft.apply(.split(title: "Morning", firstPage: 9), at: 0)
        return try await library.saveChapters(draft, for: imported)
    }

    private func draw(in book: Book) async throws -> InkAttachment {
        let strokes = [50, 64, 220].map { y in
            let points = [40, 60, 80].map { x in
                PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(x) / 100,
                              size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
            }
            let path = PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 12345))
            return PKStroke(ink: PKInk(.pen, color: y == 50 ? .blue : .red), path: path, randomSeed: UInt32(y))
        }
        let drawing = PKDrawing(strokes: strokes)
        let key = PageKey(bookID: book.id, index: 5)
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 700, height: 800), rotation: 0)
        let ink = InkPage(revision: 1, geometry: geometry, drawingData: drawing.dataRepresentation())
        let saved = try await store.saveInk(ink, for: key)
        XCTAssertTrue(saved)
        var copy = try InkAttachment.copy(from: drawing, indices: IndexSet(0..<2), page: key, geometry: geometry)
        copy.recognizedText = "潮汐手写"
        return copy
    }

    private func save(_ book: Book) async throws {
        record.revision += 1
        let saved = try await store.saveRecord(record, for: book.id)
        XCTAssertTrue(saved)
    }

    private func coordinator(_ book: Book) -> OrganizationCoordinator {
        OrganizationCoordinator(library: library, store: store, settings: settings, recognize: { _ in "未采纳-LOCAL_INK_731" }) {
            [weak self] in
            guard let self else { return nil }
            return .init(book: book, cards: record.cards, readOnly: false)
        }
    }

    private func snapshot(_ book: Book, previous: Bool = false) async throws -> OrganizationSnapshot {
        let archive = try await library.organizationArchive(for: book.id)
        let review = OrganizationReview(book: book, archive: archive, pages: 0..<8, previous: previous)
        let sections = try await review.sections(cards: record.cards)
        let input = try OrganizationInput(book: book, chapter: XCTUnwrap(review.chapter),
                                          cards: record.cards, supplements: false)
        let current = try await input.versioned().1 == review.edition?.version
        return .init(review: review, cards: record.cards, sections: sections, active: true,
                     recordUnavailable: false, outdated: !current, suggestionsCurrent: current)
    }

    private func edit(_ change: ChapterMapChange, _ snapshot: OrganizationSnapshot) async throws {
        try await library.editMap(change, in: snapshot.review, cards: snapshot.cards,
                                  sections: snapshot.sections, current: snapshot.suggestionsCurrent)
    }

    private func checkEndpoints(_ snapshot: OrganizationSnapshot, anchors: [UUID: TextAnchor],
                                copy: InkAttachment) async throws {
        let map = snapshot.chapterMap(supplements: false)
        let ai = try XCTUnwrap(map.relations.first { $0.origin == .accepted })
        let manual = try XCTUnwrap(map.relations.first { $0.kind == .contrast })
        XCTAssertEqual(manual.origin, .manual)
        XCTAssertNil(manual.suggestion)
        XCTAssertNotEqual(ai.from, manual.from)
        XCTAssertEqual(ai.to, manual.to)
        XCTAssertEqual(Set([ai.from, manual.from, ai.to]), Set(anchors.keys))
        XCTAssertEqual(map.relations.first { $0.kind == .example }?.from, manual.from)
        XCTAssertEqual(map.relations.first { $0.kind == .example }?.to, ai.from)
        for (id, anchor) in anchors {
            let original = try XCTUnwrap(map[id]?.original)
            let destination = try await snapshot.review.destination(.card(original), cards: record.cards)
            XCTAssertEqual(destination, .card(id, .text(anchor)))
        }
        let card = try XCTUnwrap(map[ai.from]?.original)
        let destination = try await snapshot.review.destination(.attachment(card, copy), cards: record.cards)
        XCTAssertEqual(destination, .source(.ink(copy.page, copy.region)))
        let drawing = try PKDrawing(data: XCTUnwrap(card.attachments.first).drawingData)
        XCTAssertEqual(drawing.strokes.map(\.randomSeed), [50, 64])
        XCTAssertNotEqual(drawing.strokes.first?.ink.color, drawing.strokes.last?.ink.color)
        let original = try await store.loadInk(copy.page)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(original).drawingData).strokes.map(\.randomSeed), [50, 64, 220])
    }

    @MainActor
    private final class Service {
        var inputs: [Data] = []
        var httpBodies: [Data] = []
        var offline = false

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            typealias JSON = [String: Any]
            XCTAssertEqual(request.url?.host, "reader.invalid")
            let payload = try XCTUnwrap(request.httpBody)
            httpBodies.append(payload)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? JSON)
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            XCTAssertEqual(messages.compactMap { $0["role"] }, ["system", "user"])
            let content = try XCTUnwrap(messages.last?["content"])
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(content.utf8)) as? JSON)
            XCTAssertTrue(Set(input.keys).isSubset(of: ["title", "chapter", "author", "sections", "sources", "supplements"]))
            let sources = try XCTUnwrap(input["sources"] as? [JSON])
            XCTAssertEqual(sources.compactMap { $0["kind"] as? String },
                           ["mark", "note", "ink", "mark", "mark", "mark", "question", "answer"])
            XCTAssertEqual(sources.compactMap { $0["section"] as? Int }, [1, 1, 1, 1, 5, 7, 7, 7])
            XCTAssertEqual(sources.compactMap { $0["card"] as? Int }, [1, 1, 1, 2, 3, 4, 4, 4])
            let fields: Set<String> = ["id", "section", "card", "kind", "text"]
            for source in sources.dropLast() { XCTAssertEqual(Set(source.keys), fields) }
            let reply = try XCTUnwrap(sources.last)
            XCTAssertEqual(Set(reply.keys), fields.union(["replyTo"]))
            XCTAssertEqual(reply["replyTo"] as? Int, 7)
            inputs.append(try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]))
            if offline { throw CloudError.offline }
            let answer = """
            {"items":[{"kind":"summary","title":"起点","summary":"河流的起点。","sources":[1]},
                      {"kind":"summary","title":"河道","summary":"河道的颜色。","sources":[2,3,4]},
                      {"kind":"summary","title":"入海","summary":"河流的终点。","sources":[5]},
                      {"kind":"summary","title":"潮汐","summary":"海面的变化。","sources":[6,7,8]}],
             "relations":[{"kind":"support","from":1,"to":5,"reason":"上游的水流抵达下游。"}]}
            """
            let message = ["role": "assistant", "content": answer]
            return (try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": "stop", "message": message]]
            ]), 200)
        }
    }
}
