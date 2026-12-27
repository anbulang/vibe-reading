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
