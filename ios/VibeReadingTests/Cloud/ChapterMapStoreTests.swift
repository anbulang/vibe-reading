import XCTest
import PencilKit
@testable import VibeReading

@MainActor
final class ChapterMapStoreTests: CloudPDFTestCase {
    private var root: URL { folder.appending(path: "书库") }
    private lazy var library = BookLibrary(root: root)
    private var cards = ChapterCards()

    func testReorganizingPreservesManualDecisionsAndRejectsStaleWrites() async throws {
        let initial = try await sample()
        let item = try XCTUnwrap(initial.edition?.items.first)
        let id = try XCTUnwrap(map(initial).summaries.first?.id)
        let reader = initial.book.url.deletingLastPathComponent().appending(path: "reader.json")
        let unchangedRecord = try Data(contentsOf: reader)
        try await edit(.decide(id, .revised("我的修订")), initial)
        try await reject(.decide(id, .rejected), initial)
        let saved = try await reload(initial)
        XCTAssertEqual(saved.mapEdits.summaries[id]?.decision, .revised("我的修订"))
        XCTAssertEqual(saved.mapEdits.summaries[id]?.version, initial.edition?.version)
        XCTAssertEqual(saved.mapEdits.summaries[id]?.original, item)

        let identical = try await enhance(saved, items: [item])
        try await reject(.decide(id, .rejected), saved)
        let fresh = OrganizationItem(kind: .summary, sectionID: item.sectionID, title: "新标题",
                                     summary: "另一种表述", cardIDs: item.cardIDs, anchors: item.anchors)
        let next = try await enhance(identical, items: [fresh])
        try await reject(.decide(id, .rejected), identical)
        let reopened = try await reload(next, in: BookLibrary(root: root))
        XCTAssertEqual(reopened.mapEdits, saved.mapEdits)
        XCTAssertEqual(reopened.edition?.version, initial.edition?.version)
        XCTAssertEqual(try Data(contentsOf: reader), unchangedRecord)
        XCTAssertEqual(try map(reopened).summaries.first?.original, item)
        XCTAssertEqual(try map(reopened).summaries.first?.text, "我的修订")
        var old = next
        old.previous = true
        XCTAssertEqual(try map(old).summaries.first?.text, item.summary)
        XCTAssertEqual(old.mapEdits, .init())
        try await reject(.decide(id, .rejected), old)
    }

    private func sample() async throws -> OrganizationReview {
        let pdf = try makeBook(lines: ["2.1 Water\nAlpha.", "2.2 Air\nBeta.\nReserved passage."])
        let original = try await library.importPDF(from: pdf.url)
        var draft = ChapterDraft(book: original)
        try draft.apply(.update(title: "样章", firstPage: 1), at: 0)
        let book = try await library.saveChapters(draft, for: original)
        let alpha = try text("Alpha", in: book)
        let a = cards.upsert(alpha, action: .mark(.yellow))
        _ = try cards.upsert(text("Beta", in: book, page: 1), action: .mark(.blue))
        cards.update(a) { $0.conversation.draft = "不入图的草稿" }
        try await saveCards(book)
        let archive = try await library.organizationArchive(for: book.id)
        let review = OrganizationReview(book: book, archive: archive, pages: book.chapters[0].pages)
        let materials = try materials(review)
        let item = OrganizationItem(kind: .summary, sectionID: materials.sections[0].id, title: "水",
                                    summary: "关于水", cardIDs: [a], anchors: [alpha])
        return try await enhance(review, items: [item])
    }

    private func saveCards(_ book: Book) async throws {
        let store = ReaderStore(root: root)
        var record = try await store.loadRecord(book.id) ?? ReaderRecord()
        record.revision += 1
        record.cards = cards
        let saved = try await store.saveRecord(record, for: book.id)
        XCTAssertTrue(saved)
    }

    private func materials(_ review: OrganizationReview) throws -> ChapterMaterials {
        let outline = try ChapterOutline.read(book: review.book, chapter: XCTUnwrap(review.chapter))
        return .make(outline: outline, cards: cards)
    }

    private func enhance(_ review: OrganizationReview, items: [OrganizationItem],
                         relations: [OrganizationRelation] = []) async throws -> OrganizationReview {
        var archive = review.archive
        let input = try OrganizationInput(book: review.book, chapter: XCTUnwrap(review.chapter),
                                          cards: cards, supplements: true)
        let version = try await input.versioned().1
        let task = try XCTUnwrap(archive.begin(materials(review), version: version, for: review.book,
                                               automatic: false, send: true))
        XCTAssertTrue(archive.finish(task, items: items, relations: relations))
        try await library.saveOrganization(archive, for: review.book)
        return try await reload(review)
    }

    private func reload(_ review: OrganizationReview, in other: BookLibrary? = nil) async throws -> OrganizationReview {
        let archive = try await (other ?? library).organizationArchive(for: review.book.id)
        return .init(book: review.book, archive: archive, pages: review.pages)
    }

    private func map(_ review: OrganizationReview, current: Bool = true) throws -> ChapterMap {
        try ChapterMap(review: review, sections: materials(review).sections, cards: cards,
                       edits: review.mapEdits, supplements: true, current: current)
    }

    private func edit(_ change: ChapterMapChange, _ review: OrganizationReview, current: Bool = true) async throws {
        try await library.editMap(change, in: review, cards: cards, sections: materials(review).sections, current: current)
    }

    private func reject(_ change: ChapterMapChange, _ review: OrganizationReview, current: Bool = true,
                        line: UInt = #line) async throws {
        do {
            try await edit(change, review, current: current)
            XCTFail("失效或冲突的操作不应落盘", line: line)
        } catch OrganizationStoreError.outdated {}
    }
}

extension ChapterMapStoreTests {
    func testPositionsThemesAndSectionAdjustmentsMergeAndSurviveMissingSuggestion() async throws {
        let initial = try await sample()
        let first = try map(initial)
        let ai = try XCTUnwrap(first.summaries.first?.id)
        let a = try XCTUnwrap(first.cards.first?.id)
        let b = try XCTUnwrap(first.cards.last?.id)
        let section = first.sections[0].key
        let shift = CGSize(width: -70.75, height: 130)
        try await edit(.offset(.group(ai), shift), initial)
        try await edit(.expanded(.group(ai), false), initial)
        try await edit(.assign(b, to: ai), initial)
        try await edit(.offset(.card(b), shift), initial)
        try await edit(.title(.section(section), " 本节 "), initial)
        try await edit(.expanded(.section(section), false), initial)
        try await reject(.title(.section(section), "冲突"), initial)
        try await reject(.offset(.group(ai), .zero), initial)
        try await reject(.assign(b, to: nil), initial)
        let changed = try await reload(initial)
        let next = try await enhance(changed, items: [])
        let result = try map(next)
        let group = try XCTUnwrap(result.groups.first { $0.id == ai })
        XCTAssertTrue(group.retained)
        XCTAssertFalse(group.expanded)
        XCTAssertEqual(group.title, "水")
        XCTAssertEqual(group.cardIDs, [b])
        XCTAssertEqual(result[a]?.groupID, result.sections[0].defaultGroup)
        XCTAssertEqual(result.sections[0].title, "本节")
        XCTAssertFalse(result.sections[0].expanded)
        XCTAssertEqual(result.offsets, [.group(ai): shift, .card(b): shift])

        try await edit(.resetPosition(.card(b)), next)
        try await edit(.title(.group(ai), "新主题"), next)
        let reset = try await reload(next)
        XCTAssertEqual(reset.mapEdits.offsets, [.group(ai): shift])
        try await edit(.resetPositions, reset)
        try await edit(.assign(b, to: nil), reset)
        try await edit(.createTheme(section, title: "重读", card: a), reset)
        let latest = try await reload(reset)
        let saved = try map(latest)
        XCTAssertEqual(saved.groups.first { $0.id == ai }?.title, "新主题")
        XCTAssertEqual(saved.groups.first { $0.title == "重读" }?.cardIDs, [a])
        XCTAssertEqual(saved[b]?.groupID, saved.sections[1].defaultGroup)
        XCTAssertTrue(saved.offsets.isEmpty)
    }

    func testManualRelationsNeedLiveEndpointsAndDoNotFollowRedrawnCards() async throws {
        let shown = try await sample()
        let first = try map(shown)
        let card = try XCTUnwrap(first.cards.first)
        let a = card.id, b = try XCTUnwrap(first.cards.last?.id)
        try await reject(.connect(.support, from: a, to: a), shown)
        try await reject(.connect(.support, from: a, to: UUID()), shown)
        try await edit(.connect(.contrast, from: b, to: a), shown, current: false)
        let linked = try await reload(shown)
        try await reject(.connect(.contrast, from: a, to: b), linked)
        let relation = try XCTUnwrap(map(linked).relations.first)
        XCTAssertEqual(relation.origin, .manual)
        let before = cards
        cards.remove(a)
        let new = cards.upsert(try XCTUnwrap(card.source.text), action: .mark(.green))
        XCTAssertNotEqual(a, new)
        try await saveCards(shown.book)
        XCTAssertTrue(try map(linked).relations.isEmpty)
        try await reject(.assign(a, to: nil), linked)
        cards = before
        try await reject(.offset(.card(a), .zero), linked)
        try await saveCards(shown.book)
        XCTAssertEqual(try map(linked).relations.first?.id, relation.id)
        try await edit(.remove(relation.id), linked)
        let removed = try await reload(linked)
        XCTAssertTrue(try map(removed).relations.isEmpty)
    }

    func testAcceptAndRemoveKeepOriginalSuggestionAndSkipStaleOrConflictingDecisions() async throws {
        let initial = try await sample()
        let first = try map(initial)
        let a = first.cards[0], b = first.cards[1]
        let link = try OrganizationRelation(kind: .support, reason: "前者直接支持后者。",
            from: .init(cardID: a.id, sectionID: a.sectionID, anchor: XCTUnwrap(a.source.text)),
            to: .init(cardID: b.id, sectionID: b.sectionID, anchor: XCTUnwrap(b.source.text)))
        let shown = try await enhance(initial, items: [], relations: [link])
        try await reject(.accept(link.key), shown, current: false)
        try await edit(.accept(link.key), shown)
        try await reject(.remove(link.key), shown)
        let accepted = try await reload(shown)
        XCTAssertEqual(accepted.mapEdits.relations, [.accepted(link)])
        XCTAssertEqual(try map(accepted).relations.first?.origin, .accepted)
        try await edit(.remove(link.key), accepted)
        let removed = try await reload(accepted)
        XCTAssertEqual(removed.mapEdits.relations, [.removed(link)])
        let next = try await enhance(removed, items: [], relations: [link])
        XCTAssertTrue(try map(next).relations.isEmpty)
        try await edit(.connect(.support, from: a.id, to: b.id), next)
        let manual = try await reload(next)
        XCTAssertEqual(try map(manual).relations.first?.origin, .manual)
        try await edit(.remove(link.key), manual)
        let cleared = try await reload(manual)
        XCTAssertTrue(try map(cleared).relations.isEmpty, "移除手动关系后不应复活先前移除的同义建议")
    }

    private func ink(_ x: Int, in book: Book) -> InkAttachment {
        let page = PageKey(bookID: book.id, index: 0)
        let region = CGRect(x: x, y: 10, width: 30, height: 30)
        let points = [x, x + 15].map { point in
            PKStrokePoint(location: CGPoint(x: point, y: 15), timeOffset: Double(point) / 100,
                          size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: .init(.pen, color: .blue),
                              path: .init(controlPoints: points, creationDate: Date()))
        return InkAttachment(page: page, region: region,
            geometry: .init(canvasToPage: .identity, crop: region, rotation: 0),
            drawingData: PKDrawing(strokes: [stroke]).dataRepresentation(), recognizedText: "手写副本\(x)")
    }

    func testNoteAndTwoInkDecisionsStaySeparateThroughReloadAndEvidenceChanges() async throws {
        let initial = try await sample()
        let a = try XCTUnwrap(cards.items.first?.id)
        let one = ink(10, in: initial.book), two = ink(50, in: initial.book)
        cards.update(a) {
            $0.note = "个人原备注"
            $0.attachments = [one, two]
        }
        try await saveCards(initial.book)
        let section = try XCTUnwrap(initial.edition?.items.first?.sectionID)
        func item(_ source: OrganizationItem.PersonalSource, _ text: String) -> OrganizationItem {
            .init(kind: .summary, sectionID: section, title: text, summary: text,
                  cardIDs: [a], personalSources: [source])
        }
        let note = OrganizationItem.PersonalSource.note(cardID: a)
        let first = OrganizationItem.PersonalSource.ink(cardID: a, attachmentID: one.id)
        let second = OrganizationItem.PersonalSource.ink(cardID: a, attachmentID: two.id)
        var malformed = item(note, "缺失依据")
        malformed.personalSources = []
        XCTAssertFalse(try malformed.references(materials(initial)))
        let shown = try await enhance(initial, items: [item(note, "备注"), item(first, "甲"), item(second, "乙")])
        let summaries = try map(shown).summaries
        try await edit(.decide(summaries[0].id, .rejected), shown)
        try await edit(.decide(summaries[1].id, .revised("我的甲")), shown)
        let saved = try await reload(shown)
        let items = [item(second, "乙新"), item(first, "甲新"), item(note, "备注新")]
        let reloaded = try await enhance(saved, items: items)
        let projected = try map(reloaded).summaries
        XCTAssertEqual(projected.map(\.text), ["乙新", "我的甲", nil])
        XCTAssertEqual(projected.map(\.original.summary), ["乙新", "甲", "备注"])
        let bytes = try Data(contentsOf: initial.book.url.deletingLastPathComponent().appending(path: "organization.json"))
        let json = String(decoding: bytes, as: UTF8.self)
        for secret in ["个人原备注", "手写副本10", "不入图的草稿"] { XCTAssertFalse(json.contains(secret)) }
        cards.update(a) { $0.attachments[0].recognizedText = "更正后" }
        try await saveCards(initial.book)
        let changed = try await enhance(reloaded, items: items)
        let edited = try XCTUnwrap(map(changed).summaries.first { $0.id == summaries[1].id })
        XCTAssertTrue(edited.needsReview)
        XCTAssertEqual(edited.text, "我的甲")
    }
}

extension ChapterMapStoreTests {
    func testBadCoordinatesUnverifiedTargetsAndWriteFailureLeaveOldFileUntouched() async throws {
        let shown = try await sample()
        let file = shown.book.url.deletingLastPathComponent().appending(path: "organization.json")
        let before = try Data(contentsOf: file)
        let first = try map(shown)
        let a = try XCTUnwrap(first.cards.first?.id)
        let id = try XCTUnwrap(first.summaries.first?.id)
        for value in [CGFloat.nan, .infinity, .greatestFiniteMagnitude] {
            try await reject(.offset(.card(a), CGSize(width: value, height: 4)), shown)
        }
        try await reject(.assign(a, to: .init(section: id.section, kind: .theme(UUID()))), shown)
        try await reject(.createTheme(id.section, title: " ", card: a), shown)
        try await reject(.decide(id, .revised("\n")), shown)
        try await reject(.decide(id, .rejected), shown, current: false)
        try await reject(.title(.card(a), "不应改动原卡"), shown)
        let failing = BookLibrary(root: root, writeOrganization: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        let active = try await reload(shown, in: failing)
        do {
            try await failing.editMap(.expanded(.section(id.section), false), in: active, cards: cards,
                                      sections: materials(active).sections, current: true)
            XCTFail("写入失败应传给调用者")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testDeletedAndReimportedBookCannotReceiveOldEdits() async throws {
        let shown = try await sample()
        let snapshot = try materials(shown).sections
        let copy = folder.appending(path: "备份.pdf")
        try FileManager.default.copyItem(at: shown.book.url, to: copy)
        let shelf = try await library.shelf()
        _ = try await library.delete(XCTUnwrap(shelf.first))
        let reimported = try await library.importPDF(from: copy)
        XCTAssertEqual(reimported.id, shown.book.id)
        do {
            try await library.editMap(.resetPositions, in: shown, cards: cards, sections: snapshot, current: true)
            XCTFail("重导不接收旧编辑")
        } catch OrganizationStoreError.outdated {}
        let empty = try await library.organizationArchive(for: reimported.id)
        XCTAssertTrue(empty.records.isEmpty)
    }
}

extension ChapterMapStoreTests {
    func testPendingEnhancementKeepsConcurrentPositionAndTitleWithoutTriggeringAnotherAttempt() async throws {
        let shown = try await sample()
        let edition = try XCTUnwrap(shown.edition)
        let id = try XCTUnwrap(map(shown).summaries.first?.id)
        let (_, task) = try await library.beginOrganization(for: shown.book, origin: shown.archive.origin,
            materials: edition.materials, version: edition.version, automatic: false, send: true, makeRecent: true)
        let pending = try XCTUnwrap(task)
        let shift = CGSize(width: 9, height: 7)
        try await edit(.offset(.group(id), shift), shown)
        try await edit(.title(.group(id), "改名"), shown)
        try await reject(.title(.group(id), "不应覆盖改名"), shown)
        let disk = try await library.finishOrganization(for: shown.book, origin: shown.archive.origin,
            attempt: pending, result: .init(items: [], partial: true))
        let latest = OrganizationReview(book: shown.book, archive: disk, pages: shown.pages)
        XCTAssertEqual(latest.mapEdits.groups[id]?.title, "改名")
        XCTAssertEqual(latest.mapEdits.offsets[.group(id)], shift)
        XCTAssertEqual(latest.record?.previous, edition)
        let (_, automatic) = try await library.beginOrganization(for: shown.book, origin: disk.origin,
            materials: edition.materials, version: edition.version, automatic: true, send: true, makeRecent: false)
        XCTAssertNil(automatic)
    }

    func testCorruptDecisionWithDifferentOriginalEvidenceCannotReplaceStoredFile() async throws {
        let shown = try await sample()
        var disk = shown.archive
        var edits = shown.mapEdits
        let id = try XCTUnwrap(map(shown).summaries.first?.id)
        var item = try XCTUnwrap(shown.edition?.items.first)
        item.cardIDs = [UUID()]
        edits.summaries[id] = .init(original: item, decision: .rejected, version: "old")
        try disk.setMapEdits(edits, for: shown.pages)
        do {
            try await library.saveOrganization(disk, for: shown.book)
            XCTFail("修订不能引用另一组依据")
        } catch LibraryError.damaged {}
        let original = try await reload(shown)
        XCTAssertEqual(original.archive.origin, shown.archive.origin)
    }
}

extension ChapterMapStoreTests {
    func testUnrelatedNoteChangeDoesNotInvalidateOrLockRevisionAfterReopening() async throws {
        let initial = try await sample()
        let item = try XCTUnwrap(initial.edition?.items.first)
        let id = try XCTUnwrap(map(initial).summaries.first?.id)
        try await edit(.decide(id, .revised("首改")), initial)
        let saved = try await reload(initial)
        let b = try XCTUnwrap(cards.items.last?.id)
        cards.update(b) { $0.note = "与首张卡无关" }
        try await saveCards(initial.book)
        var latest = item
        latest.id = UUID()
        let next = try await enhance(saved, items: [latest])
        XCTAssertNotEqual(next.edition?.version, initial.edition?.version)
        library = BookLibrary(root: root)
        let opened = try await reload(next)
        let revision = try XCTUnwrap(map(opened).summaries.first)
        XCTAssertEqual(revision.original, item)
        XCTAssertFalse(revision.needsReview)
        XCTAssertTrue(revision.canDecide)
        try await edit(.decide(id, .revised("再改")), opened)
        let updated = try await reload(opened)
        XCTAssertEqual(try map(updated).summaries.first?.text, "再改")
        try await edit(.decide(id, .rejected), updated)
        let rejected = try await reload(updated)
        XCTAssertNil(try map(rejected).summaries.first?.text)
    }

    func testUnansweredQuestionCanBeRevisedAndRejectedWithoutBecomingAConclusion() async throws {
        let initial = try await sample()
        let a = try XCTUnwrap(cards.items.first?.id)
        cards.update(a) { $0.conversation.append(.reader, text: "为什么？", quote: "Alpha") }
        try await saveCards(initial.book)
        let question = try XCTUnwrap(cards[a]?.conversation.messages.first?.id)
        let source = try XCTUnwrap(initial.edition?.items.first)
        let item = OrganizationItem(kind: .summary, sectionID: source.sectionID, title: "未解",
                                    summary: "AI 误判已解", cardIDs: [a], messageIDs: [question])
        let shown = try await enhance(initial, items: [item])
        let id = try XCTUnwrap(map(shown).summaries.first?.id)
        try await reject(.decide(id, .rejected), shown, current: false)
        try await edit(.decide(id, .revised("仍未解答")), shown)
        let saved = try await reload(shown)
        let projected = try map(saved)
        XCTAssertEqual(projected.summaries.first?.text, "仍未解答")
        XCTAssertEqual(projected.summaries.first?.needsReview, true)
        XCTAssertEqual(projected.summaries.first?.canDecide, true)
        XCTAssertEqual(projected[a]?.entry.unansweredIDs, [question])
        XCTAssertEqual(projected[a]?.groupID, projected.sections[0].defaultGroup)
        try await edit(.decide(id, .rejected), saved)
        let rejected = try await reload(saved)
        XCTAssertNil(try map(rejected).summaries.first?.text)
        XCTAssertNil(try map(rejected, current: false).summaries.first?.text)
        let missing = try await enhance(rejected, items: [])
        try await reject(.decide(id, .revised("不能重建")), missing)
    }

    func testTemporaryInkTextsRemainPairedWithEachCopyAndDoNotInheritOldDecisions() async throws {
        let initial = try await sample()
        let a = try XCTUnwrap(cards.items.first?.id)
        var one = ink(10, in: initial.book), two = ink(50, in: initial.book)
        one.recognizedText = nil
        two.recognizedText = nil
        cards.update(a) { $0.attachments = [one, two] }
        try await saveCards(initial.book)
        let firstID = one.id
        let input = try OrganizationInput(book: initial.book, chapter: XCTUnwrap(initial.chapter),
                                          cards: cards, supplements: true)
        let service = CloudService(root: "https://example.invalid", credentialID: UUID())
        func answer(swapped: Bool, reverse: Bool = false) async throws -> [OrganizationItem] {
            let prepared = try await input.prepare(service: service, recognize: { copy in
                (copy.id == firstID) != swapped ? "临时蓝色转写" : "临时绿色转写"
            })
            let evidence = try XCTUnwrap(prepared.evidence)
            let ids = evidence.input.sources.filter { $0.kind == "ink" }.map(\.id).sorted(by: reverse ? (>) : (<))
            XCTAssertEqual(ids.count, 2)
            let item: [String: Any] = ["kind": "summary", "title": "书写", "summary": "两份手写。", "sources": ids]
            let content = try JSONSerialization.data(withJSONObject: ["items": [item]])
            let message = ["role": "assistant", "content": String(decoding: content, as: UTF8.self)]
            let reply = try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": "stop", "message": message]]
            ])
            return try OrganizationCloud.answer(data: reply, status: 200, evidence: evidence).items
        }
        let shown = try await enhance(initial, items: answer(swapped: false))
        let id = try XCTUnwrap(map(shown).summaries.first?.id)
        try await edit(.decide(id, .revised("我的更正")), shown)
        let saved = try await reload(shown)
        let reordered = try await enhance(saved, items: answer(swapped: false, reverse: true))
        XCTAssertEqual(try map(reordered).summaries.map(\.text), ["我的更正"])
        let changed = try await enhance(reordered, items: answer(swapped: true))
        XCTAssertEqual(changed.edition?.version, shown.edition?.version)
        let latest = try map(changed)
        XCTAssertEqual(latest.summaries.first { $0.id == id }?.needsReview, true)
        XCTAssertEqual(latest.summaries.first { $0.id == id }?.text, "我的更正")
        try await reject(.decide(id, .rejected), changed)
        let fresh = try XCTUnwrap(latest.summaries.first { $0.id != id })
        XCTAssertEqual(fresh.text, "两份手写。")
        XCTAssertTrue(fresh.canDecide)
        XCTAssertEqual(latest.summaries.first { $0.id == id }?.canDecide, false)
        try await edit(.decide(fresh.id, .rejected), changed)
        let removed = try await reload(changed)
        let restored = try await enhance(removed, items: answer(swapped: false))
        XCTAssertEqual(try map(restored).summaries.map(\.text), ["我的更正"])
        let url = shown.book.url.deletingLastPathComponent().appending(path: "organization.json")
        let json = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(json.contains("临时蓝色转写"))
        XCTAssertFalse(json.contains("临时绿色转写"))
    }
}

extension ChapterMapStoreTests {
    func testChangedLiveNotesCannotReconstructOldRejectedOrRevisedSuggestionsBeforeReorganizing() async throws {
        let initial = try await sample()
        let first = try map(initial)
        let items = first.cards.enumerated().map { i, card in
            cards.update(card.id) { $0.note = "原备注\(i)" }
            return OrganizationItem(kind: .summary, sectionID: card.sectionID, title: "备注\(i)",
                                    summary: "旧提炼\(i)", cardIDs: [card.id],
                                    personalSources: [.note(cardID: card.id)])
        }
        try await saveCards(initial.book)
        let shown = try await enhance(initial, items: items)
        let summaries = try map(shown).summaries
        let rejected = try XCTUnwrap(summaries.first?.id)
        let revised = try XCTUnwrap(summaries.last?.id)
        try await edit(.decide(rejected, .rejected), shown)
        try await edit(.decide(revised, .revised("我的保留意见")), shown)
        for card in first.cards { cards.update(card.id) { $0.note = "稍后才改的备注" } }
        try await saveCards(initial.book)
        let reopened = try await reload(shown, in: BookLibrary(root: root))
        let current = try await reopened.suggestionsAreCurrent(cards: cards)
        XCTAssertFalse(current)
        let stale = try map(reopened, current: current)
        XCTAssertEqual(stale.summaries.count, 2)
        XCTAssertEqual(stale.summaries.first { $0.id == rejected }?.decision, .rejected)
        XCTAssertEqual(stale.summaries.first { $0.id == revised }?.text, "我的保留意见")
        XCTAssertEqual(stale.summaries.compactMap(\.text), ["我的保留意见"])
        XCTAssertTrue(stale.summaries.allSatisfy { !$0.canDecide && $0.needsReview })
        let raw = try map(shown, current: false)
        XCTAssertTrue(raw.summaries.allSatisfy { $0.original.textDigests == nil })
    }
}

extension ChapterMapStoreTests {
    private func response(_ review: OrganizationReview, order: [Int],
                          links: [[String: Any]] = []) async throws -> OrganizationCloud.Result {
        let input = try OrganizationInput(book: review.book, chapter: XCTUnwrap(review.chapter),
                                          cards: cards, supplements: true)
        let prepared = try await input.prepare(service: .init(root: "https://example.invalid", credentialID: UUID()),
                                               recognize: { _ in nil })
        let evidence = try XCTUnwrap(prepared.evidence)
        if !links.isEmpty {
            XCTAssertEqual(evidence.input.sources.prefix(2).map(\.kind), ["mark", "mark"])
            XCTAssertEqual(evidence.input.sources.prefix(2).map(\.section), [1, 2])
        }
        let items = order.enumerated().map { position, number -> [String: Any] in
            ["kind": "summary", "title": "提炼\(position)", "summary": "第\(number)项的解释。", "sources": [number]]
        }
        let content = try JSONSerialization.data(withJSONObject: ["items": items, "relations": links])
        let message = ["role": "assistant", "content": String(decoding: content, as: UTF8.self)]
        let reply = try JSONSerialization.data(withJSONObject: [
            "choices": [["finish_reason": "stop", "message": message]]
        ])
        let result = try OrganizationCloud.answer(data: reply, status: 200, evidence: evidence)
        XCTAssertEqual(result.relations.count, links.count)
        return result
    }

    func testVerifiedMarkAndNoteBeforeFirstHeadingAllowReviewWithoutGrouping() async throws {
        try await checkDecisions(lines: ["Alpha.\n2.1 Water\nBeta.", "2.2 Air\nGamma."])
    }

    func testVerifiedMarkAndNoteWithoutHeadingsAllowReviewWithoutGrouping() async throws {
        try await checkDecisions(lines: ["Alpha and Beta."])
    }

    private func markedIntroduction(lines: [String]) async throws -> (OrganizationReview, UUID, TextAnchor) {
        let pdf = try makeBook(lines: lines)
        let original = try await library.importPDF(from: pdf.url)
        var draft = ChapterDraft(book: original)
        try draft.apply(.update(title: "确认章", firstPage: 1), at: 0)
        let book = try await library.saveChapters(draft, for: original)
        let anchor = try text("Alpha", in: book)
        let id = cards.upsert(anchor, action: .mark(.yellow))
        cards.update(id) { $0.note = "这是一条备注。" }
        try await saveCards(book)
        let archive = try await library.organizationArchive(for: book.id)
        let review = OrganizationReview(book: book, archive: archive, pages: book.chapters[0].pages)
        let parsed = try await response(review, order: [1, 2])
        return (try await enhance(review, items: parsed.items), id, anchor)
    }

    private func checkDecisions(lines: [String]) async throws {
        let (shown, id, anchor) = try await markedIntroduction(lines: lines)
        let graph = try map(shown)
        let section = try XCTUnwrap(graph.sections.first)
        XCTAssertTrue(section.source.needsReview)
        XCTAssertEqual(graph.sections.count, lines.count == 1 ? 1 : 3)
        let mark = try XCTUnwrap(graph.summaries.first)
        let note = try XCTUnwrap(graph.summaries.last)
        XCTAssertEqual(mark.original.anchors, [anchor])
        XCTAssertEqual(note.original.personalSources, [.note(cardID: id)])
        XCTAssertTrue(graph.summaries.allSatisfy { $0.canDecide && $0.needsReview })
        XCTAssertEqual(graph[id]?.groupID, section.defaultGroup)
        try await reject(.decide(note.id, .rejected), shown, current: false)
        try await edit(.decide(mark.id, .revised("我的理解")), shown)
        try await edit(.decide(note.id, .rejected), shown)
        library = BookLibrary(root: root)
        let saved = try await reload(shown)
        let next = try await enhance(saved, items: response(saved, order: [2, 1]).items)
        let restored = try map(next)
        XCTAssertEqual(ChapterMapReview(restored).summaries.map(\.text), ["我的理解"])
        XCTAssertEqual(restored.summaries.first?.decision, .rejected)
        XCTAssertTrue(restored.summaries.allSatisfy(\.needsReview))
        XCTAssertEqual(restored[id]?.groupID, section.defaultGroup)
        cards.update(id) { $0.note = "改写后不沿用旧依据。" }
        try await saveCards(shown.book)
        try await reject(.decide(note.id, .revised("过期")), next)
    }

    func testRenamingChapterWithoutHeadingsKeepsPersonalThemeAndDecisions() async throws {
        try await checkRename(lines: ["Alpha and Beta."])
    }

    func testRenamingChapterKeepsPersonalThemeAndDecisionsBeforeFirstHeading() async throws {
        try await checkRename(lines: ["Alpha.\n2.1 Water\nBeta.", "2.2 Air\nGamma."])
    }

    private func checkRename(lines: [String]) async throws {
        let (shown, id, original) = try await markedIntroduction(lines: lines)
        let graph = try map(shown)
        let key = try XCTUnwrap(graph[id]?.section)
        let mark = try XCTUnwrap(graph.summaries.first)
        let note = try XCTUnwrap(graph.summaries.last)
        try await edit(.decide(mark.id, .revised("我的理解")), shown)
        try await edit(.decide(note.id, .rejected), shown)
        try await edit(.createTheme(key, title: "我的主题", card: id), shown)
        let assigned = try await reload(shown)
        let theme = try XCTUnwrap(assigned.mapEdits.assignments[id])
        let shift = CGSize(width: -32, height: 65)
        try await edit(.offset(.group(theme), shift), assigned)
        try await edit(.expanded(.group(theme), false), assigned)
        try await edit(.offset(.section(key), shift), assigned)

        var draft = ChapterDraft(book: shown.book)
        try draft.apply(.update(title: "新章名", firstPage: 1), at: 0)
        let renamed = try await library.saveChapters(draft, for: shown.book)
        let archive = try await library.organizationArchive(for: renamed.id)
        let review = OrganizationReview(book: renamed, archive: archive, pages: shown.pages)
        let preview = try map(review, current: false)
        XCTAssertFalse(preview.canEdit)
        XCTAssertEqual(preview[id]?.groupID.kind, theme.kind)
        XCTAssertEqual(preview.summaries.map(\.decision), [.revised("我的理解"), .rejected])
        XCTAssertFalse(preview.summaries.contains(where: \.canDecide))
        let summary = try XCTUnwrap(ChapterMapReview(preview).summaries.first)
        let source = summary.id.section.source
        let anchor = try XCTUnwrap(summary.original.anchors.first)
        var wrong = anchor
        wrong.rects[0].origin.x += 20
        try await rejectPassage(source, wrong, in: review)
        try await rejectPassage(key.source, anchor, in: review)
        let destination = try await review.destination(.passage(source, anchor), cards: cards)
        XCTAssertEqual(destination, .source(.text(original)))
        try await reject(.decide(mark.id, .rejected), assigned)
        _ = try await enhance(review, items: response(review, order: [2, 1]).items)

        library = BookLibrary(root: root)
        let book = try await library.open(id: renamed.id)
        let disk = try await library.organizationArchive(for: book.id)
        let reopened = OrganizationReview(book: book, archive: disk, pages: shown.pages)
        let restored = try map(reopened)
        XCTAssertEqual(restored.summaries.map(\.decision), [.rejected, .revised("我的理解")])
        XCTAssertTrue(restored.summaries.allSatisfy { $0.canDecide && $0.needsReview })
        let card = try XCTUnwrap(restored[id])
        XCTAssertEqual(card.groupID.section.source.title, "新章名")
        XCTAssertEqual(card.groupID.kind, theme.kind)
        XCTAssertEqual(restored.offsets[.section(card.section)], shift)
        let group = try XCTUnwrap(restored.groups.first { $0.id.kind == theme.kind })
        XCTAssertEqual(group.id.section.source.title, "新章名")
        XCTAssertEqual(group.title, "我的主题")
        XCTAssertEqual(group.cardIDs, [id])
        XCTAssertFalse(group.expanded)
        XCTAssertEqual(restored.offsets[.group(group.id)], shift)
        var history = reopened
        history.previous = true
        try await rejectPassage(source, anchor, in: history)
        let historical = try await history.destination(.passage(key.source, anchor), cards: cards)
        XCTAssertEqual(historical, .source(.text(original)))
    }

    private func rejectPassage(_ source: ChapterOutline.Source, _ anchor: TextAnchor,
                               in review: OrganizationReview, line: UInt = #line) async throws {
        do {
            _ = try await review.destination(.passage(source, anchor), cards: cards)
            XCTFail("不能沿用范围或原文失配的出处", line: line)
        } catch OrganizationStoreError.outdated {}
    }

    func testRenamingChapterKeepsThemeForUnplacedInkAddedAfterOrganization() async throws {
        let (shown, _, anchor) = try await markedIntroduction(lines: ["2.1 One\nAlpha.\n2.2 Two\nBeta."])
        let saved = try XCTUnwrap(shown.edition?.materials)
        XCTAssertEqual(saved.sections.compactMap(\.source.heading).count, 2)
        let id = UUID()
        let copy = ink(10, in: shown.book)
        cards.insert(.init(id: id, source: .ink(copy.page, copy.region), inkCopies: [copy]))
        try await saveCards(shown.book)
        let current = try await shown.sections(cards: cards)
        let key = try XCTUnwrap(map(shown, current: false)[id]?.section)
        XCTAssertTrue(current.contains { $0.source == key.source && $0.source.needsReview })
        XCTAssertFalse(saved.sections.contains { $0.source == key.source })
        let shift = CGSize(width: 51, height: -12)
        try await edit(.createTheme(key, title: "本页手写", card: id), shown, current: false)
        try await edit(.offset(.section(key), shift), shown, current: false)
        let assigned = try await reload(shown)
        let theme = try XCTUnwrap(assigned.mapEdits.assignments[id])
        try await edit(.expanded(.group(theme), false), assigned, current: false)
        try await edit(.offset(.group(theme), shift), assigned, current: false)

        var draft = ChapterDraft(book: shown.book)
        try draft.apply(.update(title: "新章名", firstPage: 1), at: 0)
        let renamed = try await library.saveChapters(draft, for: shown.book)
        let archive = try await library.organizationArchive(for: renamed.id)
        let preview = OrganizationReview(book: renamed, archive: archive, pages: shown.pages)
        let fresh = try await enhance(preview, items: [])
        let reopened = try await reload(fresh, in: BookLibrary(root: root))
        for review in [preview, reopened] {
            let sections = try await review.sections(cards: cards)
            let graph = ChapterMap(review: review, sections: sections, cards: cards, edits: review.mapEdits,
                                   supplements: true, current: review.canEdit)
            let card = try XCTUnwrap(graph[id])
            XCTAssertEqual(card.section.source.title, "新章名")
            XCTAssertEqual(card.groupID.kind, theme.kind)
            XCTAssertEqual(graph.offsets[.section(card.section)], shift)
            XCTAssertEqual(graph.offsets[.group(card.groupID)], shift)
            XCTAssertEqual(graph.groups.first { $0.id == card.groupID }?.expanded, false)
            let page = try await review.destination(.section(card.section.source), cards: cards)
            XCTAssertEqual(page, .page(copy.page))
            try await rejectPassage(card.section.source, anchor, in: review)
        }
    }

    func testResetToUnverifiedChapterDoesNotMovePersonalThemeIntoUnverifiedPages() async throws {
        let (shown, id, anchor) = try await markedIntroduction(lines: ["Alpha and Beta."])
        let key = try XCTUnwrap(map(shown)[id]?.section)
        try await edit(.createTheme(key, title: "我的主题", card: id), shown)
        var draft = ChapterDraft(book: shown.book)
        draft.reset()
        let book = try await library.saveChapters(draft, for: shown.book)
        var archive = try await library.organizationArchive(for: book.id)
        let review = OrganizationReview(book: book, archive: archive, pages: shown.pages)
        let local = try materials(review)
        XCTAssertFalse(local.chapterVerified)
        try await rejectPassage(XCTUnwrap(local.sections.first?.source), anchor, in: review)
        _ = archive.begin(local, version: "未确认", for: book, automatic: false, send: false)
        try await library.saveOrganization(archive, for: book)
        let next = try await reload(review, in: BookLibrary(root: root))
        let graph = try map(next, current: false)
        XCTAssertEqual(graph[id]?.groupID.kind, .section)
        XCTAssertFalse(graph.groups.contains { $0.title == "我的主题" })
        XCTAssertEqual(next.mapEdits.assignments[id]?.section, key)
    }
}

extension ChapterMapStoreTests {
    func testReorderingFourSummariesKeepsMovedCollapsedGroupAndOtherCardInPlace() async throws {
        let base = try await sample()
        let mark = try XCTUnwrap(cards.items.first?.id)
        let first = ink(10, in: base.book), second = ink(50, in: base.book)
        let id = UUID()
        cards.insert(.init(id: id, source: .ink(first.page, first.region), note: "单卡三份材料",
                           inkCopies: [first, second]))
        try await saveCards(base.book)
        func refresh(_ review: OrganizationReview, _ order: [Int]) async throws -> OrganizationReview {
            let parsed = try await response(review, order: order)
            let saved = try await enhance(review, items: parsed.items)
            library = BookLibrary(root: root)
            return try await reload(saved)
        }
        let shown = try await refresh(base, [1, 2, 3, 4])
        let graph = try map(shown)
        let topic = try XCTUnwrap(graph[id]?.groupID)
        let group = ChapterMap.Node.group(topic)
        XCTAssertEqual(graph.summaries.first { $0.id == topic }?.original.personalSources, [.note(cardID: id)])
        try await edit(.offset(group, CGSize(width: -35, height: 55)), shown)
        try await edit(.expanded(group, false), shown)
        try await edit(.title(group, "我的分组名称"), shown)
        var disk = try await reload(shown)
        let expected = try ChapterMapLayout(map: map(disk))
        XCTAssertNil(expected.frames[.card(id)])
        XCTAssertNotNil(expected.frames[group])
        XCTAssertNotNil(expected.frames[.card(mark)])
        func permutations(_ ids: [Int]) -> [[Int]] {
            if ids.isEmpty { return [[]] }
            return ids.flatMap { n in permutations(ids.filter { $0 != n }).map { [n] + $0 } }
        }
        for order in permutations([1, 2, 3, 4]) {
            disk = try await refresh(disk, order)
            let next = try map(disk)
            XCTAssertEqual(next.summaries.map(\.original.summary), order.map { "第\($0)项的解释。" })
            XCTAssertTrue(next[id]?.groupID == topic, "\(order) 改变了主题")
            XCTAssertEqual(next.groups.first { $0.id == topic }?.title, "我的分组名称")
            let layout = ChapterMapLayout(map: next)
            XCTAssertNil(layout.frames[.card(id)])
            XCTAssertEqual(layout.frames[group], expected.frames[group])
            XCTAssertEqual(layout.frames[.card(mark)], expected.frames[.card(mark)])
        }
        try await edit(.decide(topic, .rejected), disk)
        let rejected = try await reload(disk)
        let next = try map(rejected)
        let newTopic = try XCTUnwrap(next[id]?.groupID)
        XCTAssertTrue(newTopic != topic)
        XCTAssertEqual(next.summaries.first { $0.id == newTopic }?.original.personalSources,
                       [.ink(cardID: id, attachmentID: first.id)])
        let reduced = try await refresh(rejected, [1])
        let restored = try map(reduced)
        XCTAssertEqual(restored[id]?.groupID, restored.sections[0].defaultGroup)
        XCTAssertTrue(reduced.mapEdits.assignments.isEmpty)
    }
}

extension ChapterMapStoreTests {
    func testManualLineRemovalDuringAIGapPreservesRemovalButDoesNotHideRedrawnCard() async throws {
        let initial = try await sample()
        let links: [[String: Any]] = [
            ["from": 1, "to": 2, "kind": "contrast", "reason": "把两处选段放在一起对比。"],
            ["from": 1, "to": 2, "kind": "support", "reason": "前者说明后者的依据。"]
        ]
        func refreshed(_ review: OrganizationReview, includeLinks: Bool) async throws -> OrganizationReview {
            let parsed = try await response(review, order: [1, 2], links: includeLinks ? links : [])
            return try await enhance(review, items: parsed.items, relations: parsed.relations)
        }
        let shown = try await refreshed(initial, includeLinks: true)
        let first = try map(shown)
        let a = first.cards[0], b = first.cards[1]
        XCTAssertEqual(first.relations.count, 2)
        for relation in first.relations { try await edit(.remove(relation.id), shown) }
        let saved = try await reload(shown)
        try await edit(.connect(.contrast, from: b.id, to: a.id), saved)
        try await edit(.connect(.support, from: a.id, to: b.id), saved)
        let missing = try await refreshed(reload(saved), includeLinks: false)
        XCTAssertEqual(missing.edition?.relations, [])
        library = BookLibrary(root: root)
        let reopened = try await reload(missing)
        let manual = try map(reopened).relations
        XCTAssertEqual(manual.map(\.origin), [.manual, .manual])
        for relation in manual { try await edit(.remove(relation.id), reopened) }
        library = BookLibrary(root: root)
        let returned = try await refreshed(reload(reopened), includeLinks: true)
        XCTAssertEqual(returned.edition?.relations.count, 2)
        XCTAssertTrue(try map(returned).relations.isEmpty)
        cards.remove(b.id)
        let newID = cards.upsert(try XCTUnwrap(b.source.text), action: .mark(.yellow))
        try await saveCards(initial.book)
        let redrawn = try await refreshed(returned, includeLinks: true)
        XCTAssertEqual(try map(redrawn).relations.map(\.to), [newID, newID])
    }

    func testAcceptedContrastUsesBothCompleteEndpointsAndSameReasonRegardlessOfOrder() async throws {
        let base = try await sample()
        func refresh(_ review: OrganizationReview, reversed: Bool, reason: String) async throws -> OrganizationReview {
            let links: [[String: Any]] = ["contrast", "support"].map {
                ["from": reversed ? 2 : 1, "to": reversed ? 1 : 2, "kind": $0, "reason": reason]
            }
            let parsed = try await response(review, order: [1, 2], links: links)
            return try await enhance(review, items: parsed.items, relations: parsed.relations)
        }
        let reason = "两处材料可以合看。"
        let shown = try await refresh(base, reversed: false, reason: reason)
        for link in try map(shown).relations { try await edit(.accept(link.id), shown) }
        library = BookLibrary(root: root)
        let reversed = try await refresh(reload(shown), reversed: true, reason: reason)
        let graph = try map(reversed)
        XCTAssertNotEqual(shown.edition?.relations, reversed.edition?.relations)
        XCTAssertEqual(graph.relations.filter { $0.kind == .contrast }.map(\.needsReview), [false])
        XCTAssertEqual(graph.relations.filter { $0.kind == .support }.map(\.needsReview), [true, false])
        let changed = try await refresh(reversed, reversed: true, reason: "现在给出不同理由。")
        let next = try map(changed)
        XCTAssertEqual(next.relations.filter { $0.kind == .contrast }.map(\.needsReview), [true])
        XCTAssertEqual(next.relations.first { $0.kind == .contrast }?.suggestion?.reason, reason)
    }
}

extension ChapterMapStoreTests {
    func testWriteFailureCanRetryButCommittedMapOnlyNeedsAnotherRead() async throws {
        let base = try await sample()
        let trigger = folder.appending(path: "阻止写入")
        let staged = folder.appending(path: "已保存.json")
        try Data().write(to: trigger)
        library = BookLibrary(root: root, writeOrganization: { data, url in
            if FileManager.default.fileExists(atPath: trigger.path) {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try AtomicFiles.write(data, to: url)
            // 模拟原子替换已成功，紧随其后的读盘遇到暂不可读的路径。
            try FileManager.default.moveItem(at: url, to: staged)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        })
        let shown = try await reload(base)
        let coordinator = OrganizationCoordinator(library: library, store: ReaderStore(root: root),
            settings: CloudSettings(), recognize: { _ in nil }) { [cards] in
                .init(book: shown.book, cards: cards, readOnly: false)
            }
        try await coordinator.reload()
        let card = try XCTUnwrap(cards.items.first?.id)
        let offset = CGSize(width: 71, height: 19)
        let sections = try materials(shown).sections
        let archive = shown.book.url.deletingLastPathComponent().appending(path: "organization.json")
        let before = try Data(contentsOf: archive)
        func save() async throws -> ChapterMapSaveResult {
            try await coordinator.saveMap(.offset(.card(card), offset), in: shown, cards: cards,
                                          sections: sections, current: true)
        }
        do {
            _ = try await save()
            XCTFail("写入失败应允许重试")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try Data(contentsOf: archive), before)
        try FileManager.default.removeItem(at: trigger)
        do {
            let result = try await save()
            XCTAssertEqual(result, .savedAwaitingRead)
        } catch { XCTFail("已经写入，不能再报告保存失败 \(error)") }
        XCTAssertNotEqual(try Data(contentsOf: staged), before)
        try FileManager.default.removeItem(at: archive)
        try FileManager.default.moveItem(at: staged, to: archive)
        try await coordinator.reload()
        let restored = try await reload(shown, in: BookLibrary(root: root))
        XCTAssertEqual(try map(restored).offsets[.card(card)], offset)
    }
}

extension ChapterMapStoreTests {
    func testEmptyPersonalThemeRemovalProtectsUndoAndRejectsStaleOrAutomaticTargets() async throws {
        let base = try await sample()
        let graph = try map(base)
        let card = try XCTUnwrap(graph.cards.first)
        let key = card.section
        try await reject(.removeTheme(card.groupID), base)
        try await reject(.removeTheme(graph.sections[0].defaultGroup), base)
        try await edit(.createTheme(key, title: "临时归组", card: card.id), base)
        let assigned = try await reload(base)
        let theme = try XCTUnwrap(assigned.mapEdits.assignments[card.id])
        try await reject(.removeTheme(theme), assigned)
        let original = cards
        cards.remove(card.id)
        try await saveCards(base.book)
        let empty = try XCTUnwrap(map(assigned).groups.first { $0.id == theme })
        XCTAssertTrue(empty.cardIDs.isEmpty)
        XCTAssertFalse(empty.canRemove)
        try await reject(.removeTheme(theme), assigned)
        cards = original
        try await saveCards(base.book)
        let undone = try await reload(assigned)
        XCTAssertEqual(try map(undone)[card.id]?.groupID, theme)
        try await edit(.restoreGrouping(card.id), undone)
        let restored = try await reload(undone)
        let removable = try XCTUnwrap(map(restored).groups.first { $0.id == theme })
        XCTAssertTrue(removable.canRemove)
        try await edit(.offset(.group(theme), .init(width: 5, height: 9)), restored)
        try await reject(.removeTheme(theme), restored)
        let moved = try await reload(restored)
        try await edit(.removeTheme(theme), moved)
        let final = try await reload(moved, in: BookLibrary(root: root))
        XCTAssertNil(final.mapEdits.groups[theme])
        XCTAssertNil(final.mapEdits.offsets[.group(theme)])
        XCTAssertFalse(try map(final).groups.contains { $0.id == theme })
        XCTAssertEqual(try map(final).cards.map(\.id), graph.cards.map(\.id))
    }
}
