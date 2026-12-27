import XCTest
@testable import VibeReading

@MainActor
final class ChapterMapTests: CloudPDFTestCase {
    func testAllEightSectionsKeepOneCardPerIdentity() throws {
        let book = try makeBook(lines: (1...8).map { "2.\($0) Topic \($0)\nAlpha and Alpha." })
        var cards = ChapterCards()
        let a = try cards.upsert(text("Alpha", in: book, page: 1), action: .mark(.yellow))
        let b = try cards.upsert(text("Alpha", in: book, page: 1, options: .backwards), action: .mark(.green))
        let c = try cards.upsert(text("Alpha", in: book, page: 4), action: .mark(.blue))
        let d = try cards.upsert(text("Alpha", in: book, page: 5), action: .mark(.pink))
        let expectedIDs = Set([a, b, c, d])
        let review = try sample(book, cards: cards)
        var sections = try XCTUnwrap(review.edition?.materials.sections)
        let duplicate = try XCTUnwrap(sections[1].cards.first)
        sections[1].cards.append(duplicate)
        let map = ChapterMap(review: review, sections: sections, cards: cards,
                             edits: .init(), supplements: false, current: true)
        XCTAssertEqual(map.sections.count, 8)
        XCTAssertEqual(map.sections.map(\.source.pages), (0..<8).map { $0..<($0 + 1) })
        XCTAssertEqual(Set(map.cards.map(\.id)), expectedIDs)
        XCTAssertEqual(map.cards.count, expectedIDs.count)
        XCTAssertEqual(map.sections.filter(\.expanded).map(\.source.title), ["2.2 Topic 2", "2.5 Topic 5", "2.6 Topic 6"])
        XCTAssertEqual(map.sections[1].cardCount, 2)
        XCTAssertEqual(map.title, "控制")
        XCTAssertNotEqual(map[a]?.source, map[b]?.source)
    }

    private func sample(_ book: Book, cards: ChapterCards = .init()) throws -> OrganizationReview {
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        _ = archive.begin(materials, version: "same", for: book, automatic: false, send: false)
        return OrganizationReview(book: book, archive: archive, pages: materials.pages)
    }
}

extension ChapterMapTests {
    private func project(_ review: OrganizationReview, cards: ChapterCards = .init(),
                         edits: ChapterMapEdits = .init(), supplements: Bool = true, current: Bool = true) throws -> ChapterMap {
        ChapterMap(review: review, sections: try XCTUnwrap(review.edition?.materials.sections),
                   cards: cards, edits: edits, supplements: supplements, current: current)
    }

    func testEmptyChapterPreservesSectionsAndSupplementIsNeverACard() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        var review = try sample(book)
        let section = try XCTUnwrap(review.edition?.materials.sections.first)
        let passage = try text("Alpha.", in: book)
        let extra = OrganizationItem(kind: .supplement, sectionID: section.id, title: "补充",
                                     summary: "未标记的例子。", anchors: [passage])
        try enhance(&review, items: [extra])
        let map = try project(review)
        XCTAssertEqual(map.sections.count, 2)
        XCTAssertTrue(map.cards.isEmpty)
        XCTAssertFalse(map.sections.contains(where: \.expanded))
        XCTAssertEqual(map.suggestions, [extra])
        XCTAssertTrue(try project(review, supplements: false).suggestions.isEmpty)
        var cards = ChapterCards()
        cards.insert(.init(id: UUID(), source: .text(passage), acceptedSupplement: extra))
        let live = try ChapterMaterials.make(outline: ChapterOutline.read(book: book, chapter: book.chapters[0]), cards: cards)
        let accepted = ChapterMap(review: review, sections: live.sections, cards: cards,
                                  edits: .init(), supplements: false, current: true)
        XCTAssertEqual(accepted.cards.first?.original.acceptedSupplement, extra)
        XCTAssertTrue(accepted.suggestions.isEmpty)
    }

    private func enhance(_ review: inout OrganizationReview, items: [OrganizationItem] = [],
                         relations: [OrganizationRelation] = []) throws {
        var archive = review.archive
        let materials = try XCTUnwrap(review.edition?.materials)
        let task = try XCTUnwrap(archive.begin(materials, version: "same", for: review.book, automatic: false, send: true))
        XCTAssertTrue(archive.finish(task, items: items, relations: relations))
        review = .init(book: review.book, archive: archive, pages: review.pages)
    }

    func testEmptyAncestorsExpandForPersonalDescendantUnlessManuallyCollapsed() throws {
        let book = try makeBook(lines: (1...4).map { "2.\($0) Topic\nAlpha." })
        var cards = ChapterCards()
        _ = try cards.upsert(text("Alpha", in: book, page: 2), action: .mark(.yellow))
        let review = try sample(book, cards: cards)
        let saved = try XCTUnwrap(review.edition?.materials)
        let sections = zip(saved.sections, [1, 3, 4, 1]).map { section, depth in
            let s = section.source
            return ChapterMaterials.Section(source: .init(title: s.title, pages: s.pages, startOffset: s.startOffset,
                endOffset: s.endOffset, heading: s.heading, depth: depth, needsReview: false), cards: section.cards)
        }
        let materials = ChapterMaterials(bookID: book.id, chapter: saved.chapter, pages: saved.pages,
                                         chapterVerified: true, sections: sections)
        var archive = review.archive
        _ = archive.begin(materials, version: "depth", for: book, automatic: false, send: false)
        let branch = OrganizationReview(book: book, archive: archive, pages: saved.pages)
        let map = try project(branch, cards: cards)
        XCTAssertEqual(map.sections.map(\.parentID), [nil, sections[0].id, sections[1].id, nil])
        XCTAssertEqual(map.sections.map(\.cardCount), [1, 1, 1, 0])
        XCTAssertEqual(map.sections.map(\.expanded), [true, true, true, false])
        archive.adjust(.init(title: "手动", expanded: false), section: sections[0], in: materials)
        let changed = try project(.init(book: book, archive: archive, pages: saved.pages), cards: cards)
        XCTAssertEqual(changed.sections[0].title, "手动")
        XCTAssertFalse(changed.sections[0].expanded)
    }

    func testOnlyIndexedLiveMessagesAndInkRemainAndMissingEvidenceIsFlagged() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let a = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let region = CGRect(x: 10, y: 10, width: 20, height: 20)
        let copy = InkAttachment(page: .init(bookID: book.id, index: 1), region: region,
            geometry: .init(canvasToPage: .identity, crop: region, rotation: 0), drawingData: Data([1]))
        cards.update(a) {
            $0.attachments = [copy]
            $0.conversation.append(.reader, text: "原问题", quote: nil)
            $0.conversation.draft = "草稿"
            $0.conversation.failed = true
        }
        var review = try sample(book, cards: cards)
        let question = try XCTUnwrap(cards[a]?.conversation.messages.first?.id)
        let item = try OrganizationItem(kind: .summary, sectionID: XCTUnwrap(review.edition?.materials.sections.first?.id),
                                        title: "甲", summary: "疑问未解。", cardIDs: [a], messageIDs: [question])
        try enhance(&review, items: [item])
        cards.update(a) {
            $0.customTitle = "我的"
            $0.note = "新备注"
            $0.attachments[0].recognizedText = "修订"
            var extra = copy
            extra.id = UUID()
            $0.attachments.append(extra)
            $0.conversation.append(.reader, text: "后来补问", quote: nil)
        }
        let map = try project(review, cards: cards)
        let shown = try XCTUnwrap(map[a])
        XCTAssertEqual(shown.original.customTitle, "我的")
        XCTAssertEqual(shown.original.note, "新备注")
        XCTAssertEqual(shown.original.attachments.map(\.recognizedText), ["修订"])
        XCTAssertEqual(shown.original.conversation.messages.map(\.text), ["原问题"])
        XCTAssertEqual(shown.original.conversation.draft, "")
        XCTAssertFalse(shown.original.conversation.failed)
        XCTAssertEqual(shown.entry.unansweredIDs, [question])
        XCTAssertEqual(map.summaries.first?.original.messageIDs, [question])
        XCTAssertEqual(map.summaries.first?.text, "疑问未解。")
        XCTAssertTrue(map.summaries.first?.needsReview == true)
        XCTAssertEqual(map[a]?.groupID, map.sections[0].defaultGroup)
        cards.update(a) {
            $0.conversation.messages.removeFirst()
            $0.attachments.removeFirst()
        }
        let missing = try project(review, cards: cards)
        XCTAssertTrue(missing[a]?.original.attachments.isEmpty == true)
        XCTAssertTrue(missing[a]?.entry.messages.isEmpty == true)
        XCTAssertTrue(missing.summaries.first?.needsReview == true)
        XCTAssertEqual(missing[a]?.groupID, missing.sections.first?.defaultGroup)
    }
}

extension ChapterMapTests {
    private func pair() throws -> (OrganizationReview, ChapterCards, OrganizationItem, OrganizationRelation) {
        let book = try makeBook(lines: ["2.1 First\nAlpha and Alpha.", "2.2 Last\nBeta and Beta."])
        var cards = ChapterCards()
        let first = try text("Alpha", in: book)
        let second = try text("Beta", in: book, page: 1)
        let a = cards.upsert(first, action: .mark(.green))
        let b = cards.upsert(second, action: .mark(.blue))
        var review = try sample(book, cards: cards)
        let sections = try XCTUnwrap(review.edition?.materials.sections)
        let item = OrganizationItem(kind: .summary, sectionID: sections[0].id, title: "甲",
                                    summary: "原建议。", cardIDs: [a], anchors: [first])
        let relation = OrganizationRelation(kind: .support, reason: "甲支持乙。",
            from: .init(cardID: a, sectionID: sections[0].id, anchor: first),
            to: .init(cardID: b, sectionID: sections[1].id, anchor: second))
        try enhance(&review, items: [item], relations: [relation])
        return (review, cards, item, relation)
    }

    func testManualRegroupingWinsWithoutChangingTheOriginalSection() throws {
        let (review, cards, _, relation) = try pair()
        let initial = try project(review, cards: cards)
        let a = relation.from.cardID
        let target = ChapterMapEdits.GroupID(section: initial.sections[1].key, kind: .theme(UUID()))
        var edits = ChapterMapEdits()
        edits.groups[target] = .init(title: "我的主题", expanded: false)
        edits.assignments[a] = target
        edits.offsets[.group(target)] = CGSize(width: 80, height: -30)
        let encoded = try JSONEncoder().encode(edits)
        let loaded = try JSONDecoder().decode(ChapterMapEdits.self, from: encoded)
        XCTAssertEqual(loaded, edits)
        let map = try project(review, cards: cards, edits: loaded)
        XCTAssertEqual(map[a]?.sectionID, relation.from.sectionID)
        XCTAssertEqual(map[a]?.groupID, target)
        XCTAssertEqual(map.sections.map(\.cardCount), [0, 2])
        let group = try XCTUnwrap(map.groups.first { $0.id == target })
        XCTAssertEqual(group.title, "我的主题")
        XCTAssertEqual(group.cardIDs, [a])
        XCTAssertFalse(group.expanded)
        XCTAssertEqual(map.offsets[.group(target)], CGSize(width: 80, height: -30))
        XCTAssertEqual(map.relations.first?.suggestion, relation)
    }

    func testNewResponseIDsDoNotReplaceReviewedTextOrResurrectRejectedThemes() throws {
        let (base, cards, item, _) = try pair()
        var review = base
        let first = try project(review, cards: cards)
        let id = try XCTUnwrap(first.summaries.first?.id)
        let a = item.cardIDs[0]
        let topic = try XCTUnwrap(first[a]?.groupID)
        XCTAssertNotEqual(topic, first.sections[0].defaultGroup)
        var edits = ChapterMapEdits()
        edits.groups[topic] = .init(title: "自定", expanded: false)
        edits.summaries[id] = .init(original: item, decision: .revised("我的修订"), version: "same")
        let replacement = OrganizationItem(kind: .summary, sectionID: item.sectionID, title: "另一种分法",
                                           summary: "新版内容。", cardIDs: [a], anchors: item.anchors)
        try enhance(&review, items: [replacement])
        let map = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(map[a]?.groupID, topic)
        XCTAssertEqual(map.groups.first(where: { $0.id == topic })?.title, "自定")
        XCTAssertEqual(map.summaries.count, 1)
        XCTAssertEqual(map.summaries.first?.text, "我的修订")
        XCTAssertEqual(map.summaries.first?.original, item)
        edits.summaries[id] = .init(original: item, decision: .rejected, version: "same")
        let rejected = try project(review, cards: cards, edits: edits)
        XCTAssertNil(rejected.summaries.first?.text)
        XCTAssertEqual(rejected[a]?.groupID, first.sections[0].defaultGroup)
        edits.summaries[id] = .init(original: item, decision: .revised("保留"), version: "same")
        try enhance(&review)
        let stale = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(stale.summaries.first?.text, "保留")
        XCTAssertTrue(stale.summaries.first?.needsReview == true)
        XCTAssertEqual(stale[a]?.groupID, first.sections[0].defaultGroup)
    }

    func testAIRequiresBothExactAnchorsEvenForSameWordAndCardInSameSection() throws {
        let (review, cards, _, relation) = try pair()
        let fresh = try project(review, cards: cards)
        XCTAssertEqual(fresh.relations.first?.origin, .suggested)
        for endpoint in [relation.from, relation.to] {
            var changed = cards
            let word = endpoint.anchor
            let other = try text(word.quote, in: review.book, page: word.page.index, options: .backwards)
            changed.update(endpoint.cardID) { $0.source = .text(other) }
            XCTAssertTrue(try project(review, cards: changed).relations.isEmpty)
            var moved = word
            moved.rects[0].origin.x += 2
            changed.update(endpoint.cardID) { $0.source = .text(moved) }
            XCTAssertTrue(try project(review, cards: changed).relations.isEmpty)
        }
        var edits = ChapterMapEdits()
        edits.relations = [.accepted(relation)]
        XCTAssertEqual(try project(review, cards: cards, edits: edits).relations.first?.origin, .accepted)
        let old = try project(review, cards: cards, edits: edits, current: false)
        XCTAssertTrue(old.relations.first?.needsReview == true)
        XCTAssertEqual(old.relations.first?.suggestion, relation)
        edits.relations = [.removed(relation)]
        XCTAssertTrue(try project(review, cards: cards, edits: edits).relations.isEmpty)
    }

    func testOfflineRelationsUseDirectionAndUUIDAndRecoverOnlyAfterUndo() throws {
        let (review, cards, _, relation) = try pair()
        let a = relation.from.cardID, b = relation.to.cardID
        let local = try sample(review.book, cards: cards)
        var edits = ChapterMapEdits()
        edits.relations = [.manual(.support, from: a, to: b), .manual(.support, from: b, to: a),
                           .manual(.contrast, from: a, to: b), .manual(.contrast, from: b, to: a),
                           .manual(.example, from: a, to: a)]
        var deleted = cards
        deleted.remove(a)
        XCTAssertTrue(try project(local, cards: deleted, edits: edits).relations.isEmpty)
        let newID = deleted.upsert(relation.from.anchor, action: .mark(.yellow))
        let redrawn = try sample(review.book, cards: deleted)
        let after = try project(redrawn, cards: deleted, edits: edits)
        XCTAssertNotNil(after[newID])
        XCTAssertTrue(after.relations.isEmpty)
        let restored = try project(local, cards: cards, edits: edits)
        XCTAssertEqual(restored.relations.map(\.origin), [.manual, .manual, .manual])
        XCTAssertEqual(restored.relations.map(\.from), [a, b, a])
        XCTAssertEqual(restored.relations.map(\.to), [b, a, b])
        XCTAssertEqual(try project(review, cards: cards, edits: edits).relations.count, 3)
    }

    func testPreviousEditionWithIdenticalInputKeepsItsOwnEvidenceAndIgnoresLiveEdits() throws {
        let (base, cards, item, relation) = try pair()
        var review = base
        try enhance(&review)
        review.previous = true
        var edits = ChapterMapEdits()
        edits.relations = [.manual(.contrast, from: relation.from.cardID, to: relation.to.cardID)]
        let previous = try project(review, cards: cards, edits: edits)
        XCTAssertTrue(previous.previous)
        XCTAssertFalse(previous.canEdit)
        XCTAssertFalse(previous.current)
        XCTAssertEqual(previous.summaries.first?.original, item)
        XCTAssertTrue(previous.summaries.first?.needsReview == true)
        XCTAssertEqual(previous.summaries.first?.canDecide, false)
        XCTAssertEqual(previous.relations.first?.suggestion, relation)
        XCTAssertTrue(previous.relations.first?.needsReview == true)
    }
}

extension ChapterMapTests {
    func testAcceptedButNoLongerProposedRelationIsKeptOnlyForReview() throws {
        let (original, cards, _, relation) = try pair()
        var review = original
        try enhance(&review)
        var edits = ChapterMapEdits()
        edits.relations = [.accepted(relation)]
        let map = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(map.relations.first?.suggestion, relation)
        XCTAssertEqual(map.relations.first?.origin, .accepted)
        XCTAssertTrue(map.relations.first?.needsReview == true)
    }

    func testHistoricalSnapshotCannotRestoreFilteredEntriesOrShowNewCards() throws {
        let (base, cards, _, relation) = try pair()
        var review = base
        try enhance(&review)
        review.previous = true
        var sections = try XCTUnwrap(review.edition?.materials.sections)
        sections[0].cards = []
        var live = cards
        let new = try live.upsert(text("and", in: review.book), action: .mark(.yellow))
        sections[0].cards.append(.init(id: new, needsReview: false, attachmentIDs: [], messages: []))
        let map = ChapterMap(review: review, sections: sections, cards: live, edits: .init(), supplements: true, current: true)
        XCTAssertEqual(map.cards.map(\.id), [relation.to.cardID])
        XCTAssertTrue(map.relations.isEmpty)
    }

    func testUnknownRangeKeepsPersonalInkAndCannotBecomeAITheme() throws {
        let book = try makeBook(lines: ["No section heading\nAlpha."])
        let region = CGRect(x: 10, y: 10, width: 20, height: 20)
        let copy = InkAttachment(page: .init(bookID: book.id, index: 0), region: region,
            geometry: .init(canvasToPage: .identity, crop: region, rotation: 0), drawingData: Data([1]))
        let id = UUID()
        var cards = ChapterCards()
        cards.insert(.init(id: id, source: .ink(copy.page, copy.region), inkCopies: [copy]))
        var review = try sample(book, cards: cards)
        let section = try XCTUnwrap(review.edition?.materials.sections.first)
        let item = OrganizationItem(kind: .summary, sectionID: section.id, title: "手写",
                                    summary: "待核对。", cardIDs: [id])
        try enhance(&review, items: [item])
        let map = try project(review, cards: cards)
        XCTAssertTrue(map.sections[0].source.needsReview)
        XCTAssertEqual(map[id]?.groupID, map.sections[0].defaultGroup)
        XCTAssertEqual(map[id]?.original.attachments, [copy])
        XCTAssertTrue(map.summaries.first?.needsReview == true)
        cards.update(id) { $0.attachments[0].id = UUID() }
        XCTAssertNil(try project(review, cards: cards)[id])
    }
}

extension ChapterMapTests {
    func testRenamedAITopicWithManualMembersSurvivesWhenAIStopsReturningIt() throws {
        let (base, cards, _, relation) = try pair()
        var review = base
        let first = try project(review, cards: cards)
        let topic = try XCTUnwrap(first[relation.from.cardID]?.groupID)
        var edits = ChapterMapEdits()
        edits.groups[topic] = .init(title: "我整理的主题", expanded: false)
        edits.assignments[relation.to.cardID] = topic
        edits.offsets[.group(topic)] = .init(width: 15, height: -20)
        try enhance(&review)
        let reloaded = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(reloaded[relation.to.cardID]?.groupID, topic)
        let group = try XCTUnwrap(reloaded.groups.first(where: { $0.id == topic }))
        XCTAssertEqual(group.title, "我整理的主题")
        XCTAssertFalse(group.expanded)
        XCTAssertEqual(reloaded.offsets[.group(group.id)], .init(width: 15, height: -20))
        XCTAssertTrue(reloaded.summaries.isEmpty)
    }
}

extension ChapterMapTests {
    func testReorderedOverlappingAnchorsDoNotResetTheDecision() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        let short = try text("Al", in: book), long = try text("Alpha", in: book)
        var cards = ChapterCards()
        let a = cards.upsert(short, action: .mark(.green))
        let b = cards.upsert(long, action: .mark(.blue))
        var review = try sample(book, cards: cards)
        let sectionID = try XCTUnwrap(review.edition?.materials.sections.first?.id)
        let item = OrganizationItem(kind: .summary, sectionID: sectionID, title: "甲乙", summary: "共同点。",
                                    cardIDs: [a, b], anchors: [short, long])
        try enhance(&review, items: [item])
        let id = try XCTUnwrap(project(review, cards: cards).summaries.first?.id)
        var edits = ChapterMapEdits()
        edits.summaries[id] = .init(original: item, decision: .rejected, version: "same")
        var reversed = item
        reversed.id = UUID()
        reversed.cardIDs.reverse()
        reversed.anchors.reverse()
        try enhance(&review, items: [reversed])
        let map = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(map.summaries.first?.decision, .rejected)
        XCTAssertEqual(map[a]?.groupID, map.sections[0].defaultGroup)
    }
}

extension ChapterMapTests {
    func testSameCardWithEditedNoteRetainsPriorRevisionForReviewOnly() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let a = try cards.upsert(text("Alpha", in: book), action: .mark(.green))
        cards.update(a) { $0.note = "旧笔记" }
        var review = try sample(book, cards: cards)
        let materials = try XCTUnwrap(review.edition?.materials)
        let item = OrganizationItem(kind: .summary, sectionID: materials.sections[0].id, title: "甲",
                                    summary: "参考笔记。", cardIDs: [a], personalSources: [.note(cardID: a)])
        try enhance(&review, items: [item])
        let id = try XCTUnwrap(project(review, cards: cards).summaries.first?.id)
        var edits = ChapterMapEdits()
        edits.summaries[id] = .init(original: item, decision: .revised("按原笔记修订"), version: "same")
        var archive = review.archive
        cards.update(a) { $0.note = "不同的笔记" }
        let job = try XCTUnwrap(archive.begin(materials, version: "changed", for: book, automatic: false, send: true))
        var fresh = item
        fresh.id = UUID()
        XCTAssertTrue(archive.finish(job, items: [fresh]))
        let latest = OrganizationReview(book: book, archive: archive, pages: review.pages)
        let map = try project(latest, cards: cards, edits: edits)
        XCTAssertEqual(map.summaries.first?.text, "按原笔记修订")
        XCTAssertTrue(map.summaries.first?.needsReview == true)
    }
}

extension ChapterMapTests {
    private func ink(_ book: Book, x: CGFloat, text: String? = nil) -> InkAttachment {
        let region = CGRect(x: x, y: 10, width: 20, height: 20)
        return InkAttachment(page: .init(bookID: book.id, index: 0), region: region,
                             geometry: .init(canvasToPage: .identity, crop: region, rotation: 0),
                             drawingData: Data([1]), recognizedText: text)
    }

    func testAnsweredQuestionIsReliableEvenWhenAnotherQuestionRemainsOpen() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        let anchor = try text("Alpha", in: book)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .mark(.green))
        cards.update(id) {
            $0.conversation.append(.reader, text: "第一问", quote: anchor.quote)
            $0.conversation.append(.assistant, text: "第一问的回答", quote: anchor.quote)
            $0.conversation.append(.reader, text: "第二问", quote: anchor.quote)
        }
        var review = try sample(book, cards: cards)
        let section = try XCTUnwrap(review.edition?.materials.sections.first)
        let history = try XCTUnwrap(cards[id]?.conversation.messages)
        let item = OrganizationItem(kind: .summary, sectionID: section.id, title: "甲", summary: "已回答。",
                                    cardIDs: [id], messageIDs: [history[0].id])
        try enhance(&review, items: [item])
        let map = try project(review, cards: cards)
        XCTAssertEqual(map[id]?.entry.unansweredIDs, [history[2].id])
        XCTAssertEqual(map.summaries.first?.needsReview, false)
        XCTAssertEqual(map[id]?.groupID, map.summaries.first?.id)
    }

    func testHistoricalInkCannotFollowTheSecondCopyAfterDeletingTheFirst() async throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        let a = ink(book, x: 10), b = ink(book, x: 50)
        var cards = ChapterCards()
        let id = UUID()
        cards.insert(.init(id: id, source: .ink(a.page, a.region), inkCopies: [a, b]))
        var review = try sample(book, cards: cards)
        try enhance(&review)
        try enhance(&review)
        review.previous = true
        let before = try await review.sections(cards: cards)
        XCTAssertEqual(before.first?.cards.first?.attachmentIDs, [a.id, b.id])
        cards.update(id) {
            $0.attachments.removeFirst()
            $0.source = .ink(b.page, b.region)
        }
        let filtered = try await review.sections(cards: cards)
        XCTAssertTrue(filtered.flatMap(\.cards).isEmpty)
        let map = ChapterMap(review: review, sections: filtered, cards: cards, edits: .init(), supplements: false, current: false)
        XCTAssertNil(map[id])
        var ambiguous = before
        ambiguous[0].cards = [.init(id: id, needsReview: true, attachmentIDs: [b.id], messages: [])]
        let old = ChapterMap(review: review, sections: ambiguous, cards: cards, edits: .init(), supplements: false, current: false)
        XCTAssertNil(old[id])
    }
}

extension ChapterMapTests {
    func testPersonalSourcesKeepSeparateDecisionsAcrossReorderedReplies() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        let a = ink(book, x: 10, text: "第一份手写")
        let b = ink(book, x: 50, text: "第二份手写")
        var cards = ChapterCards()
        let id = try cards.upsert(text("Alpha", in: book), action: .mark(.pink))
        cards.update(id) {
            $0.note = "个人备注"
            $0.attachments = [a, b]
        }
        var review = try sample(book, cards: cards)
        let outline = try ChapterOutline.read(book: book, chapter: book.chapters[0])
        let evidence = try XCTUnwrap(OrganizationEvidence.make(
            outline: outline, materials: XCTUnwrap(review.edition?.materials), cards: cards, supplements: false,
            service: .init(root: "https://books.invalid", credentialID: UUID())
        ))
        XCTAssertEqual(evidence.input.sources.map(\.kind), ["mark", "note", "ink", "ink"])
        let request = try OrganizationCloud.request(evidence, model: "model", key: "synthetic")
        let body = try String(decoding: XCTUnwrap(request.httpBody), as: UTF8.self)
        for local in [a.id.uuidString, b.id.uuidString, id.uuidString, "attachmentID", "personalSources", "textDigests"] {
            XCTAssertFalse(body.contains(local))
        }
        func reply(_ sources: [Int]) throws -> [OrganizationItem] {
            let items = sources.map { #"{"kind":"summary","title":"主题","summary":"归纳\#($0)。","sources":[\#($0)]}"# }
            let message = ["role": "assistant", "content": "{\"items\":[\(items.joined(separator: ","))]}"]
            let data = try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": "stop", "message": message]]
            ])
            let result = try OrganizationCloud.answer(data: data, status: 200, evidence: evidence)
            return try JSONDecoder().decode([OrganizationItem].self, from: JSONEncoder().encode(result.items))
        }
        let items = try reply([2, 3, 4])
        XCTAssertEqual(items.count, 3)
        try enhance(&review, items: items)
        let original = try project(review, cards: cards)
        XCTAssertEqual(original.summaries.map(\.text), ["归纳2。", "归纳3。", "归纳4。"])
        var edits = ChapterMapEdits()
        let note = try XCTUnwrap(original.summaries.first)
        edits.summaries[note.id] = .init(original: note.original, decision: .rejected, version: "same")
        try enhance(&review, items: reply([4, 3, 2]))
        let reversed = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(reversed.summaries.map(\.text), ["归纳4。", "归纳3。", nil])
        var different = cards
        different.update(id) { $0.note = "换过的备注" }
        let mismatch = try project(review, cards: different)
        XCTAssertEqual(mismatch.summaries.last?.canDecide, false)
        XCTAssertEqual(mismatch.summaries.last?.needsReview, true)
        XCTAssertEqual(mismatch.summaries.first?.canDecide, true)
        try enhance(&review, items: reply([3]))
        let onlyInk = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(onlyInk.summaries.first?.text, "归纳3。")
        cards.update(id) { $0.attachments = [b] }
        XCTAssertTrue(try project(review, cards: cards).summaries.first?.needsReview == true)
    }

    func testLegacyPersonalSummariesStayDistinctWithoutGuessingTheirSources() throws {
        let (base, cards, item, _) = try pair()
        var review = base
        let old = ["旧建议甲。", "旧建议乙。"].map {
            OrganizationItem(kind: .summary, sectionID: item.sectionID, title: "旧资料",
                             summary: $0, cardIDs: item.cardIDs)
        }
        let legacy = try JSONDecoder().decode([OrganizationItem].self, from: JSONEncoder().encode(old))
        try enhance(&review, items: legacy)
        let map = try project(review, cards: cards)
        XCTAssertEqual(map.summaries.map(\.text), ["旧建议甲。", "旧建议乙。"])
        XCTAssertTrue(map.summaries.allSatisfy(\.needsReview))
    }
}

extension ChapterMapTests {
    func testLegacyNoteDecisionStillAppliesToItsOwnEditionButCannotHideAChangedNote() throws {
        let (base, originals, item, _) = try pair()
        var review = base
        var cards = originals
        let card = item.cardIDs[0]
        cards.update(card) { $0.note = "原来的笔记" }
        let proposal = OrganizationItem(kind: .summary, sectionID: item.sectionID,
            title: "主题", summary: "旧建议", cardIDs: [card], personalSources: [.note(cardID: card)])
        try enhance(&review, items: [proposal])
        let key = try XCTUnwrap(project(review, cards: cards).sections.first?.key)
        let legacy = ChapterMap.GroupID(section: key, kind: .ai(.init(proposal)))
        var edits = ChapterMapEdits()
        edits.summaries[legacy] = .init(original: proposal, decision: .rejected, version: "same")
        let opened = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(opened.summaries.first?.decision, .rejected)
        cards.update(card) { $0.note = "完全不同" }
        var changed = proposal
        changed.id = UUID()
        try enhance(&review, items: [changed])
        let fresh = try project(review, cards: cards, edits: edits)
        XCTAssertEqual(fresh.summaries.first?.text, "旧建议")
        XCTAssertNil(fresh.summaries.first?.decision)
    }
}

extension ChapterMapTests {
    func testReadOnlyProjectionKeepsEvidenceChecksWithoutOfferingDecisions() throws {
        let (review, cards, _, relation) = try pair()
        var sections = try XCTUnwrap(review.edition?.materials.sections)
        let preview = ChapterMap(review: review, sections: sections, cards: cards, edits: .init(),
                                 supplements: true, current: true, writable: false)
        XCTAssertFalse(preview.canEdit)
        XCTAssertTrue(preview.current)
        XCTAssertEqual(preview.summaries.first?.canDecide, false)
        XCTAssertEqual(preview.summaries.first?.needsReview, false)
        XCTAssertEqual(preview.relations.first?.suggestion, relation)
        XCTAssertEqual(preview[relation.from.cardID]?.groupID, preview.summaries.first?.id)

        sections[1].cards = [.init(id: relation.to.cardID, needsReview: true, attachmentIDs: [], messages: [])]
        let uncertain = ChapterMap(review: review, sections: sections, cards: cards, edits: .init(),
                                   supplements: true, current: true, writable: false)
        XCTAssertTrue(uncertain.relations.isEmpty)
    }
}

extension ChapterMapTests {
    func testUnheadedSectionDoesNotOverrideUnverifiedCardOrAttachment() throws {
        let book = try makeBook(lines: ["Alpha and Alpha."])
        let first = try text("Alpha", in: book)
        let second = try text("Alpha", in: book, options: .backwards)
        var cards = ChapterCards()
        let id = cards.upsert(first, action: .mark(.yellow))
        let copy = InkAttachment(page: first.page, region: first.rects[0],
            geometry: .init(canvasToPage: .identity, crop: first.rects[0], rotation: 0),
            drawingData: Data([1]), recognizedText: "确认的手写")
        cards.update(id) { $0.attachments = [copy] }
        var review = try sample(book, cards: cards)
        let section = try XCTUnwrap(review.edition?.materials.sections.first)
        let mark = OrganizationItem(kind: .summary, sectionID: section.id, title: "同词",
                                    summary: "原文提炼。", cardIDs: [id], anchors: [first])
        let ink = OrganizationItem(kind: .summary, sectionID: section.id, title: "手写",
                                   summary: "手写提炼。", cardIDs: [id],
                                   personalSources: [.ink(cardID: id, attachmentID: copy.id)])
        try enhance(&review, items: [mark, ink])
        let verified = try project(review, cards: cards)
        XCTAssertEqual(verified.summaries.map(\.canDecide), [true, true])
        XCTAssertTrue(verified.groups.allSatisfy { !$0.isAITopic })
        var unplaced = section
        unplaced.cards = [.init(id: id, needsReview: true, attachmentIDs: [copy.id], messages: [])]
        let suspect = ChapterMap(review: review, sections: [unplaced], cards: cards, edits: .init(),
                                 supplements: false, current: true)
        XCTAssertEqual(suspect.summaries.map(\.canDecide), [false, false])
        cards.update(id) {
            $0.source = .text(second)
            $0.attachments[0].id = UUID()
        }
        XCTAssertEqual(try project(review, cards: cards).summaries.map(\.canDecide), [false, false])
    }
}

extension ChapterMapTests {
    func testReversedContrastWithDifferentAnchorStillNeedsReview() throws {
        let (base, cards, _, pair) = try pair()
        let accepted = OrganizationRelation(kind: .contrast, reason: pair.reason, from: pair.from, to: pair.to)
        let other = try text("Alpha", in: base.book, options: .backwards)
        let newEnd = OrganizationRelation.Endpoint(cardID: pair.from.cardID, sectionID: pair.from.sectionID,
                                                   anchor: other)
        var latest = base
        try enhance(&latest, relations: [.init(kind: .contrast, reason: pair.reason, from: pair.to, to: newEnd)])
        let edits = ChapterMapEdits(relations: [.accepted(accepted)])
        let graph = try project(latest, cards: cards, edits: edits)
        XCTAssertEqual(graph.relations.map(\.needsReview), [true])
        XCTAssertEqual(graph.relations.first?.suggestion, accepted)
    }
}
