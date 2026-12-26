import XCTest
@testable import VibeReading

@MainActor
final class ChapterMapReviewTests: CloudPDFTestCase {
    func testRevisionAndRejectionAreSharedByBothViews() async throws {
        let snapshot = try await sample()
        let map = snapshot.chapterMap(supplements: true)
        let first = try XCTUnwrap(map.summaries.first)
        let second = try XCTUnwrap(map.summaries.last)
        XCTAssertTrue(second.needsReview)
        XCTAssertTrue(second.canDecide)
        try await edit(.decide(first.id, .revised("我重新解释。")), snapshot)
        try await edit(.decide(second.id, .rejected), snapshot)
        let reopened = try await reload(snapshot)
        let review = ChapterMapReview(reopened.chapterMap(supplements: true))
        XCTAssertEqual(review.summaries.map(\.id), [first.id])
        let visible = review.outline.flatMap(\.summaries)
        XCTAssertEqual(visible.map(\.id), [first.id])
        XCTAssertEqual(visible.first?.text, "我重新解释。")
        XCTAssertEqual(visible.first?.original.summary, "关于水的建议。")
        XCTAssertTrue(review.map.summaries.contains { $0.id == second.id && $0.decision == .rejected })
        XCTAssertFalse(review.outline.flatMap(\.groups).contains { $0.id == second.id })
    }

    func testMovedCardAppearsOnceUnderRenamedAIGroupAndKeepsSource() async throws {
        let snapshot = try await sample()
        let map = snapshot.chapterMap(supplements: false)
        let topic = try XCTUnwrap(map.summaries.first?.id)
        let card = try XCTUnwrap(map.cards.last)
        try await edit(.assign(card.id, to: topic), snapshot)
        try await edit(.title(.group(topic), "我的归纳"), snapshot)
        let reopened = try await reload(snapshot)
        let review = ChapterMapReview(reopened.chapterMap(supplements: true))
        let groups = review.outline.flatMap(\.groups).filter { $0.cardIDs.contains(card.id) }
        XCTAssertEqual(groups.map(\.title), ["我的归纳"])
        XCTAssertEqual(groups.first?.isAITopic, true)
        XCTAssertEqual(groups.first?.hasPersonalTitle, true)
        XCTAssertEqual(review.map[card.id]?.source.text?.quote, "Beta")
        XCTAssertEqual(review.map[card.id]?.section, map.sections.last?.key)
        XCTAssertEqual(review.map[card.id]?.groupID.section, map.sections.first?.key)
    }

    func testCollapsedRelationsKeepBothEndpointsAndDistinguishIdenticalTitlesOnOnePage() async throws {
        let snapshot = try await sample()
        let map = snapshot.chapterMap(supplements: true)
        let link = try XCTUnwrap(map.relations.first)
        let other = try XCTUnwrap(map.cards.first { $0.id != link.from && $0.id != link.to })
        try await edit(.expanded(.section(map.sections[0].key), false), snapshot)
        try await edit(.connect(.contrast, from: other.id, to: link.from), snapshot)
        let reopened = try await reload(snapshot)
        let review = ChapterMapReview(reopened.chapterMap(supplements: true))
        XCTAssertTrue(ChapterMapLayout(map: review.map).relations.isEmpty)
        let links = review.relations(for: link.from)
        XCTAssertEqual(Set(links.map(\.from)), [link.from, other.id])
        XCTAssertEqual(review.map[link.from]?.original.customTitle, "同一个标题")
        XCTAssertEqual(review.pageOrdinals[link.from], 1)
        XCTAssertEqual(review.pageOrdinals[other.id], 2)
        XCTAssertNil(review.pageOrdinals[link.to])
        let ai = try XCTUnwrap(links.first { $0.origin == .suggested })
        XCTAssertEqual(ai.suggestion?.from.anchor, try text("Alpha", in: snapshot.review.book))
        XCTAssertEqual(ai.suggestion?.to.anchor.quote, "Beta")
        XCTAssertEqual(ai.suggestion?.reason, "左侧事例说明右侧概念。")
        XCTAssertFalse(review.canConnect(.contrast, from: link.from, to: other.id))
        XCTAssertFalse(review.canConnect(.example, from: link.from, to: link.to))
        XCTAssertTrue(review.canConnect(.example, from: link.to, to: link.from))
        XCTAssertFalse(review.canConnect(.support, from: link.from, to: link.from))
        XCTAssertFalse(review.canConnect(.support, from: link.from, to: UUID()))
    }

    func testLongConversationAndCitationsKeepUnansweredCorrectionAndExcludeDraft() async throws {
        let snapshot = try await sample()
        let map = snapshot.chapterMap(supplements: true)
        let item = try XCTUnwrap(map.summaries.last?.original)
        let card = try XCTUnwrap(map[try XCTUnwrap(item.cardIDs.first)])
        let rows = card.dialogue()
        XCTAssertEqual(rows.count, 33)
        XCTAssertEqual(rows.first?.text, "问题0")
        XCTAssertEqual(rows.last?.corrects, 32)
        XCTAssertEqual(rows.last?.unanswered, true)
        XCTAssertEqual(rows.last?.text, "更正上一条回答：请核对。")
        XCTAssertEqual(card.dialogue(citing: item).map(\.number), [33])
        XCTAssertEqual(card.dialogue(citing: item).first?.corrects, 32)
        XCTAssertEqual(card.original.conversation.draft, "")
        var changed = item
        let citation = OrganizationItem.Citation.message(cardID: card.id, messageID: try XCTUnwrap(item.messageIDs.first))
        changed.textDigests = [citation: OrganizationItem.Citation.digest("另一条历史消息")]
        XCTAssertTrue(card.dialogue(citing: changed).isEmpty)
    }

    func testDraftCannotFollowRefreshOrReadOnlySnapshot() async throws {
        var snapshot = try await sample()
        let map = snapshot.chapterMap(supplements: true)
        let id = try XCTUnwrap(map.summaries.last?.id)
        var display = OrganizationOutputState()
        let generation = display.begin()
        display.receive(snapshot, for: generation)
        var draft = ChapterMapDraft(.revision(id), map: map, generation: generation)
        draft.text = "还有疑问"
        XCTAssertNotNil(draft.change(in: display))
        let next = display.begin()
        XCTAssertNil(draft.change(in: display))
        display.receive(snapshot, for: next)
        XCTAssertNil(draft.change(in: display))
        XCTAssertEqual(draft.text, "还有疑问")
        snapshot = .init(review: snapshot.review, cards: snapshot.cards, sections: snapshot.sections,
                         active: false, recordUnavailable: false, outdated: false, suggestionsCurrent: true)
        let inactive = display.begin()
        display.receive(snapshot, for: inactive)
        var other = ChapterMapDraft(.revision(id), map: map, generation: inactive)
        other.text = "跨书预览"
        XCTAssertNil(other.change(in: display))
        let readOnly = ChapterMapReview(snapshot.chapterMap(supplements: false))
        XCTAssertFalse(readOnly.canConnect(.support, from: map.cards[0].id, to: map.cards[1].id))
    }

    private var root: URL { folder.appending(path: "书库") }

    private lazy var library = BookLibrary(root: root)

    private func sample() async throws -> OrganizationSnapshot {
        let pdf = try makeBook(lines: ["2.1 First\nAlpha and Alpha.", "2.2 Last\nBeta."])
        let original = try await library.importPDF(from: pdf.url)
        var draft = ChapterDraft(book: original)
        try draft.apply(.update(title: "样章", firstPage: 1), at: 0)
        let book = try await library.saveChapters(draft, for: original)
        var record = ReaderRecord()
        let first = try text("Alpha", in: book)
        let last = try text("Beta", in: book, page: 1)
        let other = try record.cards.upsert(text("Alpha", in: book, options: .backwards), action: .mark(.blue))
        let a = record.cards.upsert(first, action: .mark(.green))
        let b = record.cards.upsert(last, action: .mark(.yellow))
        record.cards.update(other) { $0.customTitle = "同一个标题" }
        record.cards.update(a) {
            $0.customTitle = "同一个标题"
            for n in 0..<16 {
                $0.conversation.append(.reader, text: "问题\(n)", quote: first.quote)
                $0.conversation.append(.assistant, text: "已发送的例子\(n)", quote: first.quote)
            }
            $0.conversation.append(.reader, text: "更正上一条回答：请核对。", quote: first.quote)
            $0.conversation.draft = "草稿"
        }
        record.revision += 1
        let saved = try await ReaderStore(root: root).saveRecord(record, for: book.id)
        XCTAssertTrue(saved)
        let outline = try ChapterOutline.read(book: book, chapter: book.chapters[0])
        let materials = ChapterMaterials.make(outline: outline, cards: record.cards)
        let s = materials.sections[0].id, t = materials.sections[1].id
        let question = try XCTUnwrap(record.cards[a]?.conversation.messages.last?.id)
        let water = OrganizationItem(kind: .summary, sectionID: s, title: "水", summary: "关于水的建议。",
                                     cardIDs: [a], anchors: [first])
        let doubt = OrganizationItem(kind: .summary, sectionID: s, title: "水", summary: "有疑问的建议。",
                                     cardIDs: [a], messageIDs: [question])
        let link = OrganizationRelation(kind: .example, reason: "左侧事例说明右侧概念。",
            from: .init(cardID: a, sectionID: s, anchor: first), to: .init(cardID: b, sectionID: t, anchor: last))
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(materials, version: "same", for: book, automatic: false, send: true))
        XCTAssertTrue(archive.finish(task, items: [water, doubt], relations: [link]))
        try await library.saveOrganization(archive, for: book)
        return .init(review: .init(book: book, archive: archive, pages: materials.pages),
                     cards: record.cards, sections: materials.sections, active: true, recordUnavailable: false,
                     outdated: false, suggestionsCurrent: true)
    }

    private func reload(_ snapshot: OrganizationSnapshot) async throws -> OrganizationSnapshot {
        let book = snapshot.review.book
        let archive = try await BookLibrary(root: root).organizationArchive(for: book.id)
        return .init(review: .init(book: book, archive: archive, pages: snapshot.review.pages),
                     cards: snapshot.cards, sections: snapshot.sections, active: true, recordUnavailable: false,
                     outdated: false, suggestionsCurrent: true)
    }

    private func edit(_ change: ChapterMapChange, _ snapshot: OrganizationSnapshot) async throws {
        try await library.editMap(change, in: snapshot.review, cards: snapshot.cards,
                                                  sections: snapshot.sections, current: true)
    }
}

extension ChapterMapReviewTests {
    func testCitedNoteAndInkAreMatchedByContentAndCopyRatherThanFirstAttachment() async throws {
        let snapshot = try await sample()
        var cards = snapshot.cards
        let original = try XCTUnwrap(cards.items.first)
        let region = CGRect(x: 4, y: 4, width: 20, height: 20)
        let one = InkAttachment(page: original.source.page, region: region,
            geometry: .init(canvasToPage: .identity, crop: region, rotation: 0), drawingData: Data([1]),
            recognizedText: "第一张")
        var two = one
        two.id = UUID()
        two.recognizedText = "第二张"
        cards.update(original.id) {
            $0.attachments = [one, two]
            $0.note = "原备注"
        }
        let material = try ChapterMaterials.make(outline: ChapterOutline.read(book: snapshot.review.book,
            chapter: XCTUnwrap(snapshot.review.chapter)), cards: cards)
        func card(_ cards: ChapterCards) throws -> ChapterMap.Card {
            try XCTUnwrap(ChapterMap(review: snapshot.review, sections: material.sections, cards: cards, edits: .init(),
                                     supplements: false, current: false)[original.id])
        }
        let note = OrganizationItem.PersonalSource.note(cardID: original.id)
        let ink = OrganizationItem.PersonalSource.ink(cardID: original.id, attachmentID: two.id)
        let item = OrganizationItem(kind: .summary, sectionID: material.sections[0].id, title: "核对", summary: "依据",
            cardIDs: [original.id], personalSources: [note, ink], textDigests: [
                .personal(note): OrganizationItem.Citation.digest("原备注"),
                .personal(ink): OrganizationItem.Citation.digest("第二张")
            ])
        let cited = try card(cards).personalEvidence(for: item)
        XCTAssertEqual(cited.note, "原备注")
        XCTAssertEqual(cited.copies.map(\.id), [two.id])
        cards.update(original.id) { $0.attachments[1].recognizedText = "改过的转写"; $0.note = "改过的备注" }
        let changed = try card(cards).personalEvidence(for: item)
        XCTAssertNil(changed.note)
        XCTAssertTrue(changed.copies.isEmpty)
    }

    func testDraftValidatesTargetAndPreservesDirectionAndOriginalTitle() async throws {
        let snapshot = try await sample()
        var display = OrganizationOutputState()
        let generation = display.begin()
        display.receive(snapshot, for: generation)
        let map = snapshot.chapterMap(supplements: true)
        let from = try XCTUnwrap(map.relations.first?.from)
        let to = try XCTUnwrap(map.relations.first?.to)
        var title = ChapterMapDraft(.title(.card(from)), map: map, generation: generation)
        XCTAssertEqual(title.text, "同一个标题")
        XCTAssertNil(title.change(in: display))
        title.text = ""
        guard case .title(.card(from), "") = title.change(in: display) else { return XCTFail("允许清空个人标题") }
        var draft = ChapterMapDraft(.connect(to), map: map, generation: generation)
        draft.destination = from
        draft.kind = .example
        guard case .connect(.example, to, from) = draft.change(in: display) else { return XCTFail("方向颠倒") }
        var grouping = ChapterMapDraft(.grouping(from), map: map, generation: generation)
        XCTAssertNil(grouping.change(in: display))
        grouping.text = "新主题"
        guard case .createTheme(map.sections[0].key, "新主题", from) = grouping.change(in: display) else {
            return XCTFail("新主题应收录所选原卡")
        }
        grouping.group = map.sections[1].defaultGroup
        guard case .assign(from, map.sections[1].defaultGroup) = grouping.change(in: display) else {
            return XCTFail("应移到第二节，不能同时创建主题")
        }
    }
}

extension ChapterMapReviewTests {
    func testOutlineRefreshCanKeepHandwritingEditorButCannotReuseOldMapOrHiddenSupplements() {
        let before = ChapterMapRequest(generation: UUID(), diagram: false, supplements: true, temporary: [:])
        let sameView = ChapterMapRequest(generation: UUID(), diagram: false, supplements: true, temporary: [:])
        let hidden = ChapterMapRequest(generation: UUID(), diagram: false, supplements: false, temporary: [:])
        let diagram = ChapterMapRequest(generation: UUID(), diagram: true, supplements: true, temporary: [:])
        XCTAssertTrue(before.canKeepOutline(whileLoading: sameView))
        XCTAssertFalse(before.canKeepOutline(whileLoading: hidden))
        XCTAssertFalse(before.canKeepOutline(whileLoading: diagram))
        XCTAssertFalse(diagram.canKeepOutline(whileLoading: sameView))
    }
}
