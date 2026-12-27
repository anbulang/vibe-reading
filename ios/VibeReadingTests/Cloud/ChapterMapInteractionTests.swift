import SwiftUI
import XCTest
@testable import VibeReading

@MainActor
final class ChapterMapInteractionTests: CloudPDFTestCase {
    func testPinchingDoesNotCommitDrag() throws {
        let scene = try sample()
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: size)
        let start = try cardCenter(scene, input)
        input.begin(at: start, in: scene)
        input.move(to: CGPoint(x: start.x + 20, y: start.y), in: scene)
        XCTAssertNotNil(input.preview)
        let scale = input.viewport.scale
        input.pinch(center: start, distance: 50)
        input.pinch(center: start, distance: 100)
        XCTAssertNil(input.preview)
        XCTAssertEqual(input.viewport.scale, scale * 2, accuracy: 0.001)
        input.move(to: start, in: scene)
        XCTAssertNil(input.end(in: scene), "捏合后最后一指抬起不能选中或保存")
    }

    func testOneDropSavesAccumulatedCanvasOffsetAndMovesTheEdge() throws {
        let scene = try sample()
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: size)
        let card = ChapterMap.Node.card(scene.map.cards[0].id)
        input.readable(in: scene)
        input.zoom(by: 2)
        let start = try cardCenter(scene, input)
        input.begin(at: start, in: scene)
        input.move(to: CGPoint(x: start.x + 10, y: start.y + 2), in: scene)
        input.move(to: CGPoint(x: start.x + 60, y: start.y - 24), in: scene)
        let preview = try XCTUnwrap(input.preview)
        let before = try XCTUnwrap(scene.layout.frames[card])
        XCTAssertEqual(preview.frames[card], before.offsetBy(dx: 30, dy: -12))
        XCTAssertNotEqual(preview.relations.first?.points, scene.layout.relations.first?.points)
        XCTAssertEqual(input.end(in: scene), .move(card, .init(width: 50, height: -2)))
        XCTAssertNil(input.end(in: scene))
        XCTAssertNil(input.preview)
    }

    func testCancellationRestoresTheBoardAndTheNextTapSelectsTheSameCard() throws {
        let scene = try sample()
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: size)
        let start = try cardCenter(scene, input)
        input.begin(at: start, in: scene)
        input.move(to: .zero, in: scene)
        XCTAssertNotNil(input.preview)
        input.cancel()
        XCTAssertNil(input.preview)
        XCTAssertNil(input.end(in: scene))
        input.begin(at: start, in: scene)
        XCTAssertEqual(input.end(in: scene), .select(.node(.card(scene.map.cards[0].id))))
    }

    func testBackgroundPanAndRebuildKeepLocalViewportUntilFit() throws {
        let scene = try sample()
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: size)
        let initial = input.viewport
        input.zoom(by: 3)
        let start = CGPoint(x: size.width / 2, y: size.height / 2)
        let anchor = input.viewport.canvasPoint(start)
        input.begin(at: start, in: scene)
        input.move(to: CGPoint(x: start.x - 35, y: start.y - 30), in: scene)
        XCTAssertNil(input.end(in: scene))
        XCTAssertEqual(input.viewport.screenPoint(anchor).x, start.x - 35, accuracy: 0.001)
        let panned = input.viewport
        input.update(bounds: scene.layout.bounds, size: size)
        XCTAssertEqual(input.viewport, panned)
        input.fit()
        XCTAssertEqual(input.viewport, initial)
    }

    func testReadCardWithoutVisibleSelectionUsesFirstVisibleCardThenTopic() throws {
        let scene = try sample(writable: false)
        let first = scene.map.cards[0]
        let second = scene.map.cards[1]
        let hidden = ChapterMap.Node.section(first.groupID.section)
        let folded = ChapterMapScene(map: scene.map, temporary: [hidden: false])
        XCTAssertNil(folded.layout.frames[.card(first.id)])
        let split = CGSize(width: 280, height: 220)
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: split)
        input.readable(in: scene, preferredCardID: UUID())
        XCTAssertEqual(scene.hit(input.viewport.outputCenter), .select(.node(.card(first.id))))
        input.update(bounds: folded.layout.bounds, size: split)
        for preferred in [first.id, nil] {
            input.fit()
            input.readable(in: folded, preferredCardID: preferred)
            XCTAssertEqual(folded.hit(input.viewport.outputCenter), .select(.node(.card(second.id))))
        }
        let empty = ChapterMapScene(map: scene.map, temporary: [hidden: false, .group(second.groupID): false])
        input.update(bounds: empty.layout.bounds, size: .init(width: 280, height: 96))
        input.readable(in: empty, preferredCardID: second.id)
        XCTAssertEqual(input.viewport.scale, 1)
        XCTAssertTrue(empty.layout.topic.contains(input.viewport.outputCenter))
    }

    func testNarrowSplitPreservesZoomCenterAndRefitsTheOverviewOnReturn() throws {
        let scene = try sample(writable: false)
        let bounds = scene.layout.bounds
        let wide = CGSize(width: OutputLayout(width: 1024, ratio: 0.45).left, height: 460)
        let narrow = CGSize(width: OutputLayout(width: 760, ratio: 0.2).left, height: 420)
        XCTAssertEqual(narrow.width, 280)
        var input = ChapterMapInteraction(bounds: bounds, size: wide)
        let full = input.viewport
        input.zoom(by: 2)
        XCTAssertEqual(input.viewport.outputCenter, full.outputCenter)
        let start = CGPoint(x: wide.width / 2, y: wide.height / 2)
        input.begin(at: start, in: scene)
        input.move(to: CGPoint(x: start.x - 32, y: start.y + 10), in: scene)
        XCTAssertNil(input.end(in: scene))
        let zoomed = input.viewport
        XCTAssertNotEqual(zoomed.outputCenter, full.outputCenter)
        input.update(bounds: bounds, size: narrow)
        XCTAssertEqual(input.viewport.scale, zoomed.scale)
        XCTAssertEqual(input.viewport.outputCenter, zoomed.outputCenter)
        input.update(bounds: bounds, size: wide)
        XCTAssertEqual(input.viewport, zoomed)
        input.fit()
        input.update(bounds: bounds, size: narrow)
        XCTAssertLessThan(input.viewport.scale, full.scale)
        XCTAssertEqual(input.viewport.screenPoint(.init(x: bounds.minX, y: bounds.midY)).x, 0, accuracy: 0.001)
        XCTAssertEqual(input.viewport.screenPoint(.init(x: bounds.maxX, y: bounds.midY)).x, 280, accuracy: 0.001)
        input.update(bounds: bounds, size: wide)
        XCTAssertEqual(input.viewport, full)
    }

    func testReadOnlyExpansionIsLocalAndHiddenItemsCannotBeSelected() throws {
        let scene = try sample(writable: false)
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: size)
        let node = ChapterMap.Node.section(scene.map.sections[0].key)
        let card = ChapterMap.Node.card(scene.map.cards[0].id)
        let section = try XCTUnwrap(scene.layout.frames[node])
        let disclosure = CGPoint(x: section.minX + 22, y: section.midY)
        input.begin(at: input.viewport.screenPoint(disclosure), in: scene)
        XCTAssertEqual(input.end(in: scene), .toggle(node, false))
        let folded = ChapterMapScene(map: scene.map, temporary: [node: false])
        XCTAssertNil(folded.layout.frames[card])
        XCTAssertTrue(folded.layout.relations.isEmpty)
        XCTAssertNotNil(scene.layout.frames[card])
        let start = try cardCenter(scene, input)
        input.begin(at: start, in: scene)
        input.move(to: .zero, in: scene)
        XCTAssertNil(input.preview)
        XCTAssertNil(input.end(in: scene))
        XCTAssertEqual(ChapterMapScene(map: scene.map, temporary: [node: true]).layout.frames, scene.layout.frames)
        XCTAssertNil(scene.expanded[.section(scene.map.sections.last!.key)], "空叶节不提供折叠")
    }

    func testNewSectionCanFoldLocallyWhileArchivedSectionStaysEditable() throws {
        let scene = try sample(newSection: true)
        let first = scene.map.sections[0].key
        let second = scene.map.sections[1].key
        XCTAssertTrue(scene.map.canEdit)
        XCTAssertFalse(scene.map.canAdjustSection(first))
        XCTAssertTrue(scene.map.canAdjustSection(second))
        let folded = ChapterMapScene(map: scene.map, temporary: [.section(first): false, .section(second): false])
        XCTAssertNil(folded.layout.frames[.card(scene.map.cards[0].id)])
        XCTAssertNotNil(folded.layout.frames[.card(scene.map.cards[1].id)])
    }

    func testCollapsedParentCountsNestedSectionsEvenWhenNoCardsRemain() throws {
        let scene = try sample(writable: false, nested: true)
        let first = scene.map.sections[0]
        let folded = ChapterMapScene(map: scene.map, temporary: [.section(first.key): false])
        XCTAssertEqual(folded.descendants[first.id], 2)
        XCTAssertEqual(folded.descendants[scene.map.sections[1].id], 1)
        XCTAssertEqual(folded.layout.frames.count, 1)
        XCTAssertTrue(folded.map.cards.isEmpty)
    }

    func testOverviewKeepsCountsAndCardIdentityWithoutMiniatureParagraphs() throws {
        let scene = try sample()
        let card = scene.map.cards[0]
        let section = scene.map.sections[0]
        let distant = ChapterMapPresentation(scale: 0.15)
        XCTAssertTrue(distant.structureOnly)
        XCTAssertFalse(distant.showCardTitles)
        XCTAssertGreaterThanOrEqual(distant.sectionFont * 0.15, 7)
        XCTAssertTrue(distant.counts(section, in: scene).contains("1 张"))
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: .init(width: 120, height: 140))
        input.begin(at: try cardCenter(scene, input), in: scene)
        XCTAssertEqual(input.end(in: scene), .select(.node(.card(card.id))))
        input.readable(in: scene)
        let local = ChapterMapPresentation(scale: input.viewport.scale)
        XCTAssertFalse(local.structureOnly)
        XCTAssertTrue(local.showCardTitles)
        XCTAssertEqual(input.viewport.scale, 1)
    }

    func testOverviewDistinguishesMyRelationFromAISuggestionAndAcceptance() {
        let level = ChapterMapPresentation(scale: 0.2)
        XCTAssertTrue(level.relationOrigin(.manual).contains("我"))
        XCTAssertTrue(level.relationOrigin(.suggested).contains("AI"))
        XCTAssertTrue(level.relationOrigin(.accepted).contains("AI"))
        XCTAssertNotEqual(level.relationOrigin(.accepted), level.relationOrigin(.suggested))
    }

    func testRelationTapUsesBothEndpointsAndKind() throws {
        let scene = try sample()
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: size)
        let link = try XCTUnwrap(scene.layout.relations.first)
        let point = CGPoint(x: link.label.midX, y: link.label.midY)
        input.begin(at: input.viewport.screenPoint(point), in: scene)
        XCTAssertEqual(input.end(in: scene), .select(.relation(.init(kind: .support,
            from: scene.map.cards[0].id, to: scene.map.cards[1].id))))
    }

    func testFailedRefreshRemainsReadOnlyWhenDismissedAndUntilRetrySucceeds() throws {
        let snapshot = try freshSnapshot()
        var display = OrganizationOutputState()
        let initial = display.begin()
        display.receive(snapshot, for: initial)
        let fresh = try XCTUnwrap(display.snapshot)
        XCTAssertTrue(fresh.editable)
        XCTAssertTrue(fresh.canOrganize)
        XCTAssertTrue(display.canPersist(initial))
        let refresh = display.begin()
        display.fail(refresh, previous: false)
        XCTAssertTrue(display.showWarning)
        display.showWarning = false
        let stale = try XCTUnwrap(display.snapshot)
        XCTAssertTrue(stale.isLastRead)
        XCTAssertFalse(stale.editable)
        XCTAssertFalse(stale.canOrganize)
        XCTAssertFalse(display.canPersist(initial))
        XCTAssertFalse(display.canPersist(display.generation))
        XCTAssertNotEqual(display.generation, initial, "失败后必须替换缓存的可写场景")
        let map = stale.chapterMap(supplements: true)
        XCTAssertFalse(map.canEdit)
        XCTAssertEqual(map.cards.count, 1)
        let key = try XCTUnwrap(map.sections.first?.key)
        let folded = ChapterMapScene(map: map, temporary: [.section(key): false])
        XCTAssertEqual(folded.layout.frames.count, 1)
        let retry = display.begin()
        XCTAssertTrue(try XCTUnwrap(display.snapshot).isLastRead)
        XCTAssertFalse(display.canPersist(retry))
        display.receive(snapshot, for: retry)
        let restored = try XCTUnwrap(display.snapshot)
        XCTAssertFalse(restored.isLastRead)
        XCTAssertFalse(display.showWarning)
        XCTAssertTrue(restored.editable)
        XCTAssertTrue(restored.canOrganize)
        XCTAssertTrue(restored.chapterMap(supplements: true).canEdit)
        XCTAssertTrue(display.canPersist(retry))
        XCTAssertFalse(display.canPersist(initial))
    }

    func testOlderReadCannotDisableOrReplaceTheNewlyReadSnapshot() throws {
        let snapshot = try freshSnapshot()
        var display = OrganizationOutputState()
        let delayed = display.begin()
        let latest = display.begin()
        display.receive(snapshot, for: latest)
        display.fail(delayed, previous: false)
        XCTAssertFalse(display.showWarning)
        XCTAssertTrue(display.canPersist(latest))
        XCTAssertFalse(try XCTUnwrap(display.snapshot).isLastRead)
        let retry = display.begin()
        display.fail(retry, previous: false)
        display.receive(snapshot, for: delayed)
        XCTAssertTrue(try XCTUnwrap(display.snapshot).isLastRead)
        XCTAssertFalse(display.canPersist(delayed))
    }

    func testFailedSwitchNeverSubstitutesAReadingFromAnotherEdition() throws {
        var display = OrganizationOutputState()
        let initial = display.begin()
        display.receive(try freshSnapshot(), for: initial)
        let previous = display.begin()
        display.fail(previous, previous: true)
        XCTAssertTrue(display.failed)
        XCTAssertNil(display.snapshot)
        XCTAssertFalse(display.canPersist(initial))
    }

    private func freshSnapshot() throws -> OrganizationSnapshot {
        let book = try makeBook(lines: ["2.1 First\nAlpha."])
        var cards = ChapterCards()
        _ = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        _ = archive.begin(materials, version: "refresh", for: book, automatic: false, send: false)
        return .init(review: .init(book: book, archive: archive, pages: materials.pages), cards: cards,
                     sections: materials.sections, active: true, recordUnavailable: false,
                     outdated: false, suggestionsCurrent: true)
    }

    private let size = CGSize(width: 820, height: 740)

    private func cardCenter(_ scene: ChapterMapScene, _ input: ChapterMapInteraction) throws -> CGPoint {
        let frame = try XCTUnwrap(scene.layout.frames[.card(scene.map.cards[0].id)])
        return input.viewport.screenPoint(.init(x: frame.midX, y: frame.midY))
    }

    private func sample(writable: Bool = true, newSection: Bool = false, nested: Bool = false) throws -> ChapterMapScene {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta.", "2.3 More\nGamma."])
        var cards = ChapterCards()
        let a = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let b = try cards.upsert(text("Beta", in: book, page: 1), action: .mark(.green))
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        _ = archive.begin(materials, version: "drag", for: book, automatic: false, send: false)
        let review = OrganizationReview(book: book, archive: archive, pages: materials.pages)
        let edits = ChapterMapEdits(offsets: [.card(a): CGSize(width: 20, height: 10)],
                                    relations: [.manual(.support, from: a, to: b)])
        var sections = materials.sections
        if nested {
            sections = sections.enumerated().map { i, section in
                let source = section.source
                return .init(source: .init(title: source.title, pages: source.pages, startOffset: source.startOffset,
                    endOffset: source.endOffset, heading: source.heading, depth: i + 1, needsReview: false))
            }
        }
        if newSection {
            let first = sections[0]
            let source = first.source
            sections[0] = .init(source: .init(title: "新节", pages: source.pages, startOffset: source.startOffset,
                endOffset: source.endOffset, heading: source.heading, depth: source.depth, needsReview: true), cards: first.cards)
        }
        return ChapterMapScene(map: ChapterMap(review: review, sections: sections, cards: cards,
            edits: edits, supplements: false, current: true, writable: writable))
    }
}

extension ChapterMapInteractionTests {
    func testSavedEditBlocksBothOldCallbacksUntilNewReadAndIgnoresLateResult() throws {
        let snapshot = try freshSnapshot()
        var display = OrganizationOutputState()
        let initial = display.begin()
        display.receive(snapshot, for: initial)
        let graph = snapshot.chapterMap(supplements: true)
        let card = try XCTUnwrap(graph.cards.first?.id)
        var draft = ChapterMapDraft(.title(.card(card)), map: graph, generation: initial)
        draft.text = "保留的输入"
        XCTAssertNotNil(draft.change(in: display))
        let delayed = display.begin()
        XCTAssertTrue(display.mapDidSave(.savedAwaitingRead, from: initial))
        XCTAssertTrue(display.mapAwaitingRead)
        XCTAssertEqual(display.snapshot?.isLastRead, true)
        XCTAssertFalse(display.canPersist(initial))
        XCTAssertNil(draft.change(in: display))
        display.receive(snapshot, for: delayed)
        XCTAssertFalse(display.canPersist(display.generation))
        let failed = display.begin()
        display.fail(failed, previous: false)
        XCTAssertTrue(display.showWarning)
        XCTAssertTrue(display.mapAwaitingRead)
        let retry = display.begin()
        display.receive(snapshot, for: retry)
        XCTAssertFalse(display.mapAwaitingRead)
        XCTAssertFalse(display.mapDidSave(.savedAwaitingRead, from: initial))
        XCTAssertTrue(display.canPersist(retry))
        XCTAssertNil(draft.change(in: display))
        XCTAssertTrue(display.mapDidSave(.saved, from: retry))
        XCTAssertFalse(display.canPersist(retry))
        let fresh = display.begin()
        display.receive(snapshot, for: fresh)
        XCTAssertTrue(display.canPersist(fresh))
        XCTAssertFalse(display.mapAwaitingRead)
    }
}

extension ChapterMapInteractionTests {
    func testAccessibleNudgesHonorSavedOffsetVisibleTargetsAndReadOnlyMode() throws {
        let scene = try sample()
        let node = ChapterMap.Node.card(scene.map.cards[0].id)
        let group = ChapterMap.Node.group(scene.map.cards[0].groupID)
        let section = ChapterMap.Node.section(scene.map.sections[0].key)
        XCTAssertEqual(scene.nudge(node, .left), .move(node, .init(width: 4, height: 10)))
        XCTAssertEqual(scene.nudge(node, .right), .move(node, .init(width: 36, height: 10)))
        XCTAssertEqual(scene.nudge(group, .up), .move(group, .init(width: 0, height: -16)))
        XCTAssertEqual(scene.nudge(section, .down), .move(section, .init(width: 0, height: 16)))
        let preview = try sample(writable: false)
        let folded = ChapterMapScene(map: preview.map, temporary: [.section(preview.map.sections[0].key): false])
        XCTAssertNil(folded.nudge(.card(preview.map.cards[0].id), .right))
        XCTAssertNil(preview.nudge(.section(preview.map.sections[0].key), .right))
        XCTAssertNil(scene.nudge(.card(UUID()), .down))
        XCTAssertTrue(scene.disclosureLabel(section).contains("2.1 First"))
        XCTAssertTrue(scene.disclosureLabel(group).contains("2.1 First"))
        XCTAssertTrue(scene.disclosureLabel(group).contains("我的卡片"))
    }
}

extension ChapterMapInteractionTests {
    private func linkedSnapshot() throws -> OrganizationSnapshot {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        let first = try text("Alpha", in: book)
        let second = try text("Beta", in: book, page: 1)
        var cards = ChapterCards()
        let a = cards.upsert(first, action: .mark(.yellow))
        let b = cards.upsert(second, action: .mark(.green))
        cards.update(a) {
            $0.customTitle = "隐藏标题"
            $0.conversation.append(.reader, text: "怎么验证？", quote: nil)
            $0.conversation.append(.assistant, text: "隐藏答案", quote: nil)
        }
        cards.update(b) {
            $0.customTitle = "核对条件"
            $0.note = "隐藏备注"
        }
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        let task = try XCTUnwrap(archive.begin(materials, version: "links", for: book, automatic: false, send: true))
        func relation(_ kind: OrganizationRelation.Kind) -> OrganizationRelation {
            .init(kind: kind, reason: "隐藏依据",
                  from: .init(cardID: a, sectionID: materials.sections[0].id, anchor: first),
                  to: .init(cardID: b, sectionID: materials.sections[1].id, anchor: second))
        }
        let accepted = relation(.support)
        XCTAssertTrue(archive.finish(task, items: [], relations: [accepted, relation(.prerequisite)]))
        try archive.setMapEdits(.init(relations: [.manual(.contrast, from: a, to: b), .accepted(accepted)]),
                                for: materials.pages)
        return .init(review: .init(book: book, archive: archive, pages: materials.pages), cards: cards,
                     sections: materials.sections, active: true, recordUnavailable: false,
                     outdated: false, suggestionsCurrent: true)
    }

    func testRelationSpeechKeepsAuthorshipAndOnlyGuidedEndpointsWhileExplaining() throws {
        let snapshot = try linkedSnapshot()
        let guide = OutputGuide(snapshot: snapshot)
        let review = ChapterMapReview(snapshot.chapterMap(supplements: true))
        let links = ChapterMapScene(map: guide.map).layout.relations
        XCTAssertEqual(links.count, 3)
        for link in links {
            let owner: String
            switch link.origin {
            case .manual: owner = "我的关系"
            case .suggested: owner = "AI 建议"
            case .accepted: owner = "AI · 已采纳"
            }
            let spoken = review.relationLabel(link, guide: guide)
            XCTAssertTrue(spoken.contains(owner), spoken)
            XCTAssertTrue(spoken.contains(link.kind.reading), spoken)
            for clue in ["怎么验证？", "核对条件", "第 1 页", "第 2 页"] {
                XCTAssertTrue(spoken.contains(clue), spoken)
            }
            for privateText in ["隐藏", "Alpha", "Beta"] {
                XCTAssertFalse(spoken.contains(privateText), spoken)
            }
            let expanded = review.relationLabel(link, guide: nil)
            XCTAssertTrue(expanded.contains(owner))
            XCTAssertTrue(expanded.contains("隐藏标题"))
        }
    }

    func testGuideAndMaterialShareDisclosureBoundaryAndWholeRelationTargets() throws {
        let snapshot = try linkedSnapshot()
        let full = ChapterMapScene(map: snapshot.chapterMap(supplements: true))
        let guided = ChapterMapScene(map: OutputGuide(snapshot: snapshot).map)
        let section = ChapterMap.Node.section(full.map.sections[0].key)
        let group = ChapterMap.Node.group(full.map.cards[0].groupID)
        for node in [section, group] {
            let frame = try XCTUnwrap(full.layout.frames[node])
            for scene in [full, guided] {
                XCTAssertEqual(scene.hit(.init(x: frame.minX + 47.9, y: frame.midY)), .toggle(node, false))
                XCTAssertEqual(scene.hit(.init(x: frame.minX + 48, y: frame.midY)), .select(.node(node)))
            }
        }
        XCTAssertEqual(full.layout.relations.count, 3)
        for link in full.layout.relations {
            for scene in [full, guided] {
                XCTAssertEqual(scene.hit(.init(x: link.label.minX + 1, y: link.label.minY + 1)),
                               .select(.relation(link.id)))
                XCTAssertEqual(scene.hit(.init(x: link.label.maxX - 1, y: link.label.maxY - 1)),
                               .select(.relation(link.id)))
            }
        }
    }

    func testDisclosureAndCardSymbolsStayVisibleOnBothBackgrounds() throws {
        let map = try sample().map
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            func luminance(_ ink: Color) -> Float {
                let rgb = ink.resolve(in: environment)
                return 0.2126 * rgb.linearRed + 0.7152 * rgb.linearGreen + 0.0722 * rgb.linearBlue
            }
            func contrast(_ symbol: Color, over paper: Color) -> Float {
                let a = luminance(symbol), b = luminance(paper)
                return (max(a, b) + 0.05) / (min(a, b) + 0.05)
            }
            for guided in [false, true] {
                let style = ChapterMapStyle(guided: guided, scheme: scheme)
                for tone in style.branches(in: map).values {
                    XCTAssertGreaterThanOrEqual(contrast(tone.ink, over: style.canvas), 3)
                }
                XCTAssertGreaterThanOrEqual(contrast(style.secondary, over: style.paper), 3)
                XCTAssertGreaterThanOrEqual(contrast(style.pencil, over: style.paper), 3)
            }
        }
    }

    func testBothModesKeepDirectionOriginAndReadableInkWhenZoomedOrDark() throws {
        let links = try ChapterMapScene(map: linkedSnapshot().chapterMap(supplements: true)).layout.relations
        XCTAssertEqual(links.count, 3)
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            func luminance(_ ink: Color) -> Float {
                let rgb = ink.resolve(in: environment)
                return 0.2126 * rgb.linearRed + 0.7152 * rgb.linearGreen + 0.0722 * rgb.linearBlue
            }
            for guided in [false, true] {
                let style = ChapterMapStyle(guided: guided, scheme: scheme)
                for scale: CGFloat in [1, 0.33] {
                    let level = ChapterMapPresentation(scale: scale)
                    let marks = links.map { style.relation($0, level: level) }
                    XCTAssertEqual(Set(marks.map(\.owner)).count, 3)
                    XCTAssertEqual(Set(marks.map(\.ink)).count, 3)
                    for (link, mark) in zip(links, marks) {
                        let text = luminance(mark.ink), background = luminance(style.canvas)
                        let contrast = (max(text, background) + 0.05) / (min(text, background) + 0.05)
                        XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(scheme) \(mark.owner)")
                        XCTAssertTrue(mark.owner.contains(link.origin == .manual ? "我" : "AI"))
                        XCTAssertEqual(mark.line.dash.isEmpty, link.origin != .suggested)
                        XCTAssertEqual(mark.start, .dot)
                        XCTAssertEqual(mark.end, link.kind == .contrast ? .dot : .arrow)
                    }
                }
            }
        }
    }

    func testLaterTrunksRecedeAndNestedSectionsKeepTheirParentBranch() throws {
        let scene = try sample(writable: false)
        let nested = try sample(writable: false, nested: true)
        let folded = ChapterMapScene(map: scene.map, temporary: [.section(scene.map.sections[0].key): false])
        for scheme in [ColorScheme.light, .dark] {
            for guided in [false, true] {
                let style = ChapterMapStyle(guided: guided, scheme: scheme)
                let colors = style.branches(in: scene.map)
                let first = try XCTUnwrap(colors[scene.map.sections[0].key])
                let second = try XCTUnwrap(colors[scene.map.sections[1].key])
                let third = try XCTUnwrap(colors[scene.map.sections[2].key])
                XCTAssertNotEqual(first.trunk, second.trunk)
                let background = style.canvas.resolve(in: .init())
                func distance(_ color: Color) -> Float {
                    let rgb = color.resolve(in: .init())
                    return abs(rgb.red - background.red) + abs(rgb.green - background.green)
                        + abs(rgb.blue - background.blue)
                }
                XCTAssertLessThan(distance(third.trunk), distance(third.line))
                XCTAssertEqual(third.trunk, style.branches(in: folded.map)[scene.map.sections[2].key]?.trunk)
                let family = style.branches(in: nested.map)
                XCTAssertEqual(family.count, 3)
                XCTAssertTrue(family.values.allSatisfy { $0.line == first.line })
            }
        }
    }
}
