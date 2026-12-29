import PencilKit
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
        library = BookLibrary(root: root)
        let archive = try await library.organizationArchive(for: book.id)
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
        grouping.grouping = .existing(map.sections[1].defaultGroup)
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

extension ChapterMapReviewTests {
    func testOnlyCardReturnsToAutomaticAITopicAfterMovingAndReopening() async throws {
        let snapshot = try await sample()
        let map = snapshot.chapterMap(supplements: true)
        let topic = try XCTUnwrap(map.summaries.first?.id)
        let group = try XCTUnwrap(map.groups.first { $0.id == topic })
        XCTAssertEqual(group.cardIDs.count, 1)
        let id = try XCTUnwrap(group.cardIDs.first)
        try await edit(.createTheme(topic.section, title: "临时主题", card: id), snapshot)
        let moved = try await reload(snapshot)
        let showing = moved.chapterMap(supplements: true)
        XCTAssertFalse(showing.groups.contains { $0.id == topic })
        XCTAssertEqual(showing.groups.first { $0.title == "临时主题" }?.cardIDs, [id])
        XCTAssertEqual(showing.summaries.first?.id, topic)

        var display = OrganizationOutputState()
        let token = display.begin()
        display.receive(moved, for: token)
        var draft = ChapterMapDraft(.grouping(id), map: showing, generation: token)
        draft.grouping = .automatic
        let restore = try XCTUnwrap(draft.change(in: display))
        guard case .restoreGrouping(id) = restore else { return XCTFail("应清除个人归组") }
        try await edit(restore, moved)
        let restored = try await reload(moved)
        XCTAssertNil(restored.review.mapEdits.assignments[id])
        let final = restored.chapterMap(supplements: true)
        XCTAssertEqual(final[id]?.groupID, topic)
        XCTAssertEqual(final.groups.first { $0.id == topic }?.cardIDs, [id])
        XCTAssertEqual(final.cards.filter { $0.id == id }.count, 1)
    }
}

extension ChapterMapReviewTests {
    func testMovingToOriginalSectionStillPinsAndStaleRestoreCannotClearNewerAssignment() async throws {
        let snapshot = try await sample()
        let map = snapshot.chapterMap(supplements: true)
        let id = try XCTUnwrap(map.summaries.first?.original.cardIDs.first)
        try await edit(.assign(id, to: nil), snapshot)
        let pinned = try await reload(snapshot)
        XCTAssertEqual(pinned.review.mapEdits.assignments[id], map.sections[0].defaultGroup)
        XCTAssertTrue(pinned.chapterMap(supplements: true)[id]?.manuallyGrouped == true)
        try await edit(.assign(id, to: map.sections[1].defaultGroup), pinned)
        do {
            try await edit(.restoreGrouping(id), pinned)
            XCTFail("旧表单不得清除其他调整")
        } catch OrganizationStoreError.outdated {}
        let latest = try await reload(pinned)
        XCTAssertEqual(latest.review.mapEdits.assignments[id], map.sections[1].defaultGroup)
    }
}

extension ChapterMapReviewTests {
    private func inkSamples(_ snapshot: OrganizationSnapshot, revision: UInt64 = 1,
                            seed: UInt32 = 12) throws -> [InkCandidate] {
        let strokes = [50.0, 210.0].map { y in
            let points = [40.0, 70.0].map { x in
                PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: x / 100,
                              size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
            }
            return PKStroke(ink: .init(.pen, color: .blue), path: .init(controlPoints: points,
                            creationDate: Date(timeIntervalSince1970: 1234567890)), randomSeed: seed)
        }
        let ink = InkPage(revision: revision, geometry: .init(canvasToPage: .identity,
            crop: CGRect(x: 0, y: 0, width: 400, height: 600), rotation: 0),
            drawingData: PKDrawing(strokes: strokes).dataRepresentation())
        return try ChapterInk.candidates(page: .init(bookID: snapshot.review.book.id, index: 0),
                                         ink: ink, cards: snapshot.cards, ignored: [])
    }

    func testFailedRefreshKeepsInkCorrectionAndIntentionalEmptyUntilCandidatesRevalidated() async throws {
        let snapshot = try await sample()
        var display = OrganizationOutputState()
        let generation = display.begin()
        display.receive(snapshot, for: generation)
        let samples = try inkSamples(snapshot)
        XCTAssertEqual(samples.count, 2)
        display.receiveInk(samples, for: generation)
        display.correctInk("我改的文字", candidate: samples[0], for: generation)
        display.correctInk("", candidate: samples[1], for: generation)
        let failed = display.begin()
        display.fail(failed, previous: false)
        XCTAssertTrue(try XCTUnwrap(display.snapshot).isLastRead)
        display.correctInk("失效行", candidate: samples[0], for: generation)
        XCTAssertEqual(Set(display.retainedInkDrafts.map(\.text)), ["我改的文字", ""])
        XCTAssertFalse(display.canPersist(failed))
        let next = display.begin()
        display.receive(snapshot, for: next)
        let rescanned = try inkSamples(snapshot)
        XCTAssertNotEqual(rescanned[0].copy.id, samples[0].copy.id)
        display.receiveInk([], for: generation)
        XCTAssertNil(display.inkCorrection(for: rescanned[0]))
        display.receiveInk(rescanned, for: next)
        XCTAssertEqual(display.inkCorrection(for: rescanned[0]), "我改的文字")
        XCTAssertEqual(display.inkCorrection(for: rescanned[1]), "")
        display.correctInk("旧回调", candidate: samples[1], for: generation)
        XCTAssertEqual(display.inkCorrection(for: rescanned[1]), "")
        XCTAssertEqual(display.snapshot?.cards, snapshot.cards)
        XCTAssertEqual(display.snapshot?.review.archive, snapshot.review.archive)
    }

    func testInkDraftsCannotFollowRedrawRevisionRemovalChapterOrReimport() async throws {
        let snapshot = try await sample()
        let samples = try inkSamples(snapshot)
        var original = OrganizationOutputState()
        let token = original.begin()
        original.receive(snapshot, for: token)
        original.receiveInk(samples, for: token)
        original.correctInk("旧文字", candidate: samples[0], for: token)
        XCTAssertEqual(original.inkCorrection(for: samples[0]), "旧文字")
        for changed in [try inkSamples(snapshot, seed: 13), try inkSamples(snapshot, revision: 2),
                        Array(samples.dropFirst())] {
            var display = original
            let next = display.begin()
            display.receive(snapshot, for: next)
            display.receiveInk(changed, for: next)
            XCTAssertTrue(display.retainedInkDrafts.isEmpty)
            XCTAssertNil(display.inkCorrection(for: changed[0]))
            display.receiveInk(samples, for: next)
            XCTAssertNil(display.inkCorrection(for: samples[0]))
        }

        let review = snapshot.review
        let saved = review.archive.origin
        let reimport = OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: saved.chapterRevision, source: saved.source, revision: saved.revision, session: saved.session)
        let other = OrganizationArchive(origin: reimport, contents: review.archive.contents)
        var failedSwitch = original
        let failed = failedSwitch.begin()
        failedSwitch.fail(failed, previous: true)
        XCTAssertNil(failedSwitch.snapshot)
        for review in [OrganizationReview(book: review.book, archive: other, pages: review.pages),
                       OrganizationReview(book: review.book, archive: review.archive, pages: 0..<1)] {
            for var display in [original, failedSwitch] {
                let next = display.begin()
                display.receive(.init(review: review, cards: snapshot.cards, sections: snapshot.sections, active: true,
                                      recordUnavailable: false, outdated: false, suggestionsCurrent: false), for: next)
                XCTAssertTrue(display.retainedInkDrafts.isEmpty)
                display.receiveInk(samples, for: next)
                XCTAssertNil(display.inkCorrection(for: samples[0]))
            }
        }
    }
}

extension ChapterMapReviewTests {
    func testFinishingInkInvalidatesDelayedFieldUpdatesEvenWithoutPreviousCorrection() async throws {
        let snapshot = try await sample()
        let samples = try inkSamples(snapshot)
        var display = OrganizationOutputState()
        let token = display.begin()
        display.receive(snapshot, for: token)
        display.receiveInk(samples, for: token)
        display.correctInk("我的修正", candidate: samples[0], for: token)
        display.finishInk(samples[1], in: snapshot.review)
        display.correctInk("迟到的输入", candidate: samples[1], for: token)
        XCTAssertEqual(display.retainedInkDrafts.map(\.text), ["我的修正"])
        display.finishInk(samples[0], in: snapshot.review)
        display.correctInk("迟到的输入", candidate: samples[0], for: token)
        XCTAssertTrue(display.retainedInkDrafts.isEmpty)
    }
}

extension ChapterMapReviewTests {
    func testFailedPreviousEditionReadRetainsInkThroughRetryAndReturnToLatest() async throws {
        let sample = try await sample()
        let book = sample.review.book
        var archive = try await library.organizationArchive(for: book.id)
        let first = try XCTUnwrap(sample.review.edition)
        let task = try XCTUnwrap(archive.begin(first.materials, version: first.version, for: book,
                                               automatic: false, send: true))
        XCTAssertTrue(archive.finish(task, items: first.items))
        try await library.saveOrganization(archive, for: book)
        let latest = try await reload(sample)
        var review = latest.review
        review.previous = true
        XCTAssertEqual(review.edition, first)
        XCTAssertNotEqual(latest.review.edition?.resultID, first.resultID)
        let previous = OrganizationSnapshot(review: review, cards: latest.cards, sections: latest.sections,
            active: true, recordUnavailable: false, outdated: false, suggestionsCurrent: false)

        var display = OrganizationOutputState()
        let initial = display.begin()
        display.receive(latest, for: initial)
        let samples = try inkSamples(latest)
        display.receiveInk(samples, for: initial)
        display.correctInk("我的修正", candidate: samples[0], for: initial)
        display.correctInk("", candidate: samples[1], for: initial)
        let failed = display.begin()
        display.fail(failed, previous: true)
        XCTAssertNil(display.snapshot)
        XCTAssertTrue(display.failed)
        XCTAssertFalse(display.canPersist(initial))
        let retry = display.begin()
        display.receive(previous, for: retry)
        XCTAssertFalse(try XCTUnwrap(display.snapshot).editable)
        display.receiveInk(samples, for: retry)
        display.correctInk("上一版不能写", candidate: samples[0], for: retry)
        XCTAssertNil(display.inkCorrection(for: samples[0]))
        XCTAssertEqual(Set(display.retainedInkDrafts.map(\.text)), ["我的修正", ""])

        let current = display.begin()
        display.receive(latest, for: current)
        XCTAssertNil(display.inkCorrection(for: samples[0]), "切回后仍须核对笔迹")
        let scanned = try inkSamples(latest)
        display.receiveInk(scanned.reversed(), for: current)
        XCTAssertEqual(display.inkCorrection(for: scanned[0]), "我的修正")
        XCTAssertEqual(display.inkCorrection(for: scanned[1]), "")
    }
}

extension ChapterMapReviewTests {
    func testCanvasCardHeaderDistinguishesSameWordBySourceOrderAtEveryZoom() async throws {
        let snapshot = try await sample()
        let book = snapshot.review.book
        var cards = snapshot.cards
        let second = try cards.upsert(text("Alpha", in: book, options: .backwards), action: .mark(.green))
        let first = try cards.upsert(text("Alpha", in: book), action: .mark(.green))
        for id in [first, second] {
            cards.update(id) { $0.conversation = CardConversation(draft: "未发草稿") }
        }
        let review = ChapterMapReview(ChapterMap(review: snapshot.review, sections: snapshot.sections,
            cards: cards, edits: .init(), supplements: false, current: false))
        for scale: CGFloat in [0.15, 0.35, 1] {
            let level = ChapterMapPresentation(scale: scale)
            for (id, ordinal) in [(first, 1), (second, 2)] {
                let card = try XCTUnwrap(review.map[id])
                let label = level.structureOnly
                    ? ChapterMapCardContent(card).overviewLabel(at: review.position(card), level: level)
                    : review.cardHeaderLabel(card, level: level)
                XCTAssertTrue(label.hasPrefix("第 1 页 · 本页第 \(ordinal) 处"), label)
                if level.structureOnly { XCTAssertTrue(label.contains("同一个标题")) }
                XCTAssertFalse(label.contains("未发草稿"))
            }
        }
    }

    func testAccessibleRelationDescriptionDisambiguatesIdenticalTitlesAndReadsDirection() async throws {
        let snapshot = try await sample()
        let graph = snapshot.chapterMap(supplements: true)
        let cards = graph.cards
        try await edit(.connect(.support, from: cards[1].id, to: cards[0].id), snapshot)
        let latest = try await reload(snapshot)
        let review = ChapterMapReview(latest.chapterMap(supplements: true))
        let link = try XCTUnwrap(ChapterMapLayout(map: review.map).relations.first { $0.kind == .support })
        let label = review.relationLabel(link)
        XCTAssertTrue(label.contains("我的关系"))
        XCTAssertTrue(label.contains("甲支持乙"))
        let from = try XCTUnwrap(label.range(of: "本页第 2 处"))
        let to = try XCTUnwrap(label.range(of: "本页第 1 处"))
        XCTAssertLessThan(from.lowerBound, to.lowerBound)
        XCTAssertEqual(label.components(separatedBy: "同一个标题").count, 3)
    }

    func testClearingOnlyTitleWarnsBeforeHidingCardAndRelationButDoesNotExposeDraft() async throws {
        let snapshot = try await sample()
        var cards = snapshot.cards
        let id = cards.items[1].id
        let other = cards.items[2].id
        cards.removeHighlight(id)
        cards.update(id) { $0.conversation.draft = "只留在原卡" }
        let outline = try ChapterOutline.read(book: snapshot.review.book, chapter: XCTUnwrap(snapshot.review.chapter))
        func project() -> ChapterMap {
            let materials = ChapterMaterials.make(outline: outline, cards: cards)
            return ChapterMap(review: snapshot.review, sections: materials.sections, cards: cards,
                              edits: .init(relations: [.manual(.support, from: id, to: other)]),
                              supplements: true, current: false)
        }
        let graph = project()
        XCTAssertTrue(graph.relations.contains { $0.from == id })
        XCTAssertNil(graph[id]?.original.chat)
        var draft = ChapterMapDraft(.title(.card(id)), map: graph, generation: UUID())
        XCTAssertFalse(draft.hidesCardByClearingTitle)
        draft.text = "  "
        XCTAssertTrue(draft.hidesCardByClearingTitle)
        cards.update(id) { $0.customTitle = nil }
        let hidden = project()
        XCTAssertNil(hidden[id])
        XCTAssertFalse(hidden.relations.contains { $0.from == id })
        XCTAssertEqual(cards[id]?.conversation.draft, "只留在原卡")
        cards.update(id) {
            $0.customTitle = "恢复的标题"
            $0.note = "有可收录的备注"
        }
        var annotated = ChapterMapDraft(.title(.card(id)), map: project(), generation: UUID())
        annotated.text = ""
        XCTAssertFalse(annotated.hidesCardByClearingTitle)
    }
}

extension ChapterMapReviewTests {
    private func faces(in snapshot: OrganizationSnapshot, cards: ChapterCards) throws -> ChapterMap {
        let outline = try ChapterOutline.read(book: snapshot.review.book, chapter: XCTUnwrap(snapshot.review.chapter))
        let sections = ChapterMaterials.make(outline: outline, cards: cards).sections
        return ChapterMap(review: snapshot.review, sections: sections, cards: cards,
                          edits: .init(), supplements: true, current: true)
    }

    func testCardLeadsWithMarkedExcerptOnceAndKeepsRenamedCardAndNoteSeparate() async throws {
        let snapshot = try await sample()
        let book = snapshot.review.book
        var cards = ChapterCards()
        let first = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let second = try cards.upsert(text("Alpha", in: book, options: .backwards), action: .mark(.green))
        let title = String(repeating: "我理解的条件和限制", count: 8)
        cards.update(second) {
            $0.customTitle = " Alpha\n"
            $0.note = "个人想法"
        }
        let original = try faces(in: snapshot, cards: cards)
        for (id, color) in [(first, HighlightColor.yellow), (second, .green)] {
            let face = ChapterMapCardContent(try XCTUnwrap(original[id]))
            XCTAssertEqual(face.source, .excerpt)
            XCTAssertNil(face.title)
            XCTAssertEqual(face.text, "Alpha")
            XCTAssertEqual(face.highlight, color)
            XCTAssertEqual(face.note, id == second ? "个人想法" : nil)
            XCTAssertEqual(face.page, 1)
        }
        cards.update(second) { $0.customTitle = title }
        cards.removeHighlight(second)
        let renamed = try faces(in: snapshot, cards: cards)
        let face = ChapterMapCardContent(try XCTUnwrap(renamed[second]))
        XCTAssertEqual(face.title, title)
        XCTAssertEqual(face.text, "Alpha")
        XCTAssertNil(face.highlight)
        XCTAssertEqual(face.note, "个人想法")
    }

    func testCardShowsOnlyCollectedQuestionWithoutMarkingItAsOriginalText() async throws {
        let snapshot = try await sample()
        var cards = snapshot.cards
        let id = try XCTUnwrap(cards.items.first?.id)
        let copy = try XCTUnwrap(inkSamples(snapshot).first?.copy)
        cards.update(id) {
            $0.attachments = [copy]
            $0.note = "自己的判断"
            $0.conversation.draft = "不要展示草稿"
        }
        let face = ChapterMapCardContent(try XCTUnwrap(faces(in: snapshot, cards: cards)[id]))
        XCTAssertEqual(face.source, .question)
        XCTAssertEqual(face.title, "同一个标题")
        XCTAssertEqual(face.text, "更正上一条回答：请核对。")
        XCTAssertNil(face.highlight)
        XCTAssertNil(face.ink)
        XCTAssertEqual(face.note, "自己的判断")
        XCTAssertEqual(face.messageCount, 33)
        XCTAssertTrue(face.unanswered)
        XCTAssertEqual(face.attachmentCount, 1)
    }

    func testHandwritingUsesPrimaryCopyEvenIfBrokenAndNeverSubstitutesRecognition() async throws {
        let snapshot = try await sample()
        let copy = try XCTUnwrap(inkSamples(snapshot).first?.copy)
        let broken = InkAttachment(page: copy.page, region: copy.region, geometry: copy.geometry,
                                   drawingData: Data([1]), recognizedText: "误识别")
        XCTAssertThrowsError(try PKDrawing(data: broken.drawingData))
        for primary in [copy, broken] {
            let id = UUID()
            var cards = ChapterCards()
            cards.insert(.init(id: id, source: .ink(primary.page, primary.region), inkCopies: [primary]))
            let map = try faces(in: snapshot, cards: cards)
            let face = ChapterMapCardContent(try XCTUnwrap(map[id]))
            XCTAssertEqual(face.source, .handwriting)
            XCTAssertEqual(face.ink, primary)
            XCTAssertNil(face.title)
            XCTAssertNil(face.text)
            XCTAssertEqual(face.page, 1)
            XCTAssertEqual(face.attachmentCount, 1)
        }
    }

    func testAcceptedSupplementStaysAttributedAfterPersonalRename() async throws {
        let snapshot = try await sample()
        let anchor = try text("Beta", in: snapshot.review.book, page: 1)
        let item = OrganizationItem(kind: .supplement, sectionID: try XCTUnwrap(snapshot.sections.last?.id),
                                    title: "AI 的补充标题", summary: "补充说明", anchors: [anchor])
        let id = UUID()
        var cards = ChapterCards()
        cards.insert(.init(id: id, source: .text(anchor), acceptedSupplement: item))
        for title in [nil, "我改的标题"] {
            cards.update(id) {
                $0.customTitle = title
                $0.conversation.append(.reader, text: "我的问题", quote: nil)
            }
            let face = ChapterMapCardContent(try XCTUnwrap(faces(in: snapshot, cards: cards)[id]))
            XCTAssertEqual(face.source, .accepted)
            XCTAssertEqual(face.title, title ?? "AI 的补充标题")
            XCTAssertEqual(face.text, "Beta")
            XCTAssertEqual(face.page, 2)
            XCTAssertNil(face.highlight)
            XCTAssertTrue(face.unanswered)
        }
    }
}

extension ChapterMapReviewTests {
    func testCardOverviewReadsVisibleMetadataOnlyAtTheOverviewScale() async throws {
        let snapshot = try await sample()
        let id = try XCTUnwrap(snapshot.cards.items.first?.id)
        let copy = try XCTUnwrap(inkSamples(snapshot).first?.copy)
        var cards = snapshot.cards
        cards.update(id) {
            $0.attachments = [copy]
            $0.note = "隐藏备注"
        }
        var sections = snapshot.sections
        let index = try XCTUnwrap(sections[0].cards.firstIndex { $0.id == id })
        let entry = sections[0].cards[index]
        sections[0].cards[index] = .init(id: id, needsReview: true, attachmentIDs: [copy.id],
                                         messages: entry.messages)
        let material = OrganizationSnapshot(review: snapshot.review, cards: cards, sections: sections,
            active: true, recordUnavailable: false, outdated: false, suggestionsCurrent: true)
        let review = ChapterMapReview(material.chapterMap(supplements: true))
        let card = try XCTUnwrap(review.map[id])
        let content = ChapterMapCardContent(card)
        let position = review.position(card)
        func header(_ scale: CGFloat) -> String {
            let level = ChapterMapPresentation(scale: scale)
            return level.structureOnly ? content.overviewLabel(at: position, level: level)
                : review.cardHeaderLabel(card, level: level)
        }

        let base = "\(position) · 我的提问 · 同一个标题"
        XCTAssertEqual(header(0.279), base)
        for scale: CGFloat in [0.28, 0.499] {
            XCTAssertEqual(header(scale), "\(base) · 待核对 · 手写 1 份 · 对话 33 条 · 未答")
        }
        XCTAssertEqual(header(0.50), position)
        let clue = try XCTUnwrap(OutputGuide(snapshot: material).cardClue(id))
        XCTAssertEqual(clue.spoken, "\(position) · 我的提问 · 更正上一条回答：请核对。")
    }

    func testUntitledQuestionOverviewReadsTheDisplayedQuestionAtItsOwnPosition() async throws {
        let snapshot = try await sample()
        var cards = snapshot.cards
        let id = try XCTUnwrap(cards.items.first?.id)
        cards.update(id) {
            $0.customTitle = nil
            $0.conversation = .init()
            $0.conversation.append(.reader, text: "如何区分两次出现？", quote: "Alpha")
            $0.conversation.append(.assistant, text: "按位置区分", quote: "Alpha")
            $0.conversation.draft = "未发送"
        }
        let map = try faces(in: snapshot, cards: cards)
        let card = try XCTUnwrap(map[id])
        let review = ChapterMapReview(map)
        let content = ChapterMapCardContent(card)
        let level = ChapterMapPresentation(scale: 0.4)
        XCTAssertTrue(level.structureOnly && level.showCardTitles)
        XCTAssertEqual(content.overviewHeading, "如何区分两次出现？")
        let spoken = content.overviewLabel(at: review.position(card), level: level)
        XCTAssertTrue(spoken.hasPrefix("第 1 页 · 本页第 1 处"), spoken)
        XCTAssertTrue(spoken.contains("我的提问"), spoken)
        XCTAssertTrue(spoken.hasSuffix("如何区分两次出现？ · 对话 2 条"), spoken)
        for hidden in ["Alpha", "按位置区分", "未发送"] {
            XCTAssertFalse(spoken.contains(hidden), spoken)
        }
    }
}
