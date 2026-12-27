import XCTest
import PencilKit
@testable import VibeReading

@MainActor
final class OrganizationAdoptionTests: CloudPDFTestCase {
    private var root: URL { folder.appending(path: "书库") }
    private lazy var library = BookLibrary(root: root)
    private lazy var store = ReaderStore(root: root)

    private func sample(cards: ChapterCards = .init()) async throws -> OrganizationReview {
        let pdf = try makeBook(lines: ["2.1 Water\nThe water is clear.", "2.2 Air\nThe air is clear.\nReserve.",
                                       "Other chapter."])
        let original = try await library.importPDF(from: pdf.url)
        var draft = ChapterDraft(book: original)
        try draft.apply(.update(title: "样章", firstPage: 1), at: 0)
        try draft.apply(.split(title: "下章", firstPage: 3), at: 0)
        let book = try await library.saveChapters(draft, for: original)
        let chapter = book.chapters[0]
        let outline = try ChapterOutline.read(book: book, chapter: chapter)
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let passages = try OrganizationPassages(outline, materials: materials, cards: cards, supplements: true)
        let items = try materials.sections.map { section -> OrganizationItem in
            guard case let .verified(quote) = passages.passage(for: section.source, in: outline)
            else { throw LibraryError.damaged }
            return OrganizationItem(kind: .supplement, sectionID: section.id, title: "补充标题",
                                    summary: "AI 观点 \(section.id)", anchors: [quote])
        }
        let version = try await OrganizationInput(book: book, chapter: chapter, cards: cards, supplements: true).versioned().1
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(materials, version: version, for: book, automatic: true, send: true))
        XCTAssertTrue(archive.finish(task, items: items))
        try await library.saveOrganization(archive, for: book)
        let saved = try await library.organizationArchive(for: book.id)
        return OrganizationReview(book: book, archive: saved, pages: chapter.pages)
    }

    func testAcceptedSupplementsAreDistinctFromReaderNotesAndRemainAfterReorganization() async throws {
        let review = try await sample()
        let items = try XCTUnwrap(review.edition?.items)
        XCTAssertEqual(items.count, 2)
        var cards = ChapterCards()
        XCTAssertTrue(review.visibleItems(cards: cards, supplements: false).isEmpty)
        for item in items {
            cards = try await review.accepting(item, cards: cards, supplements: true)
            let saved = try XCTUnwrap(cards.items.last)
            XCTAssertEqual(saved.acceptedSupplement, item)
            XCTAssertNil(saved.note)
            XCTAssertNil(saved.highlight)
            XCTAssertEqual(saved.source.text, item.anchors.first)
            XCTAssertTrue(saved.hasDetails)
            XCTAssertFalse(review.visibleItems(cards: cards, supplements: true).contains(item))
        }
        let saved = try JSONDecoder().decode(ChapterCards.self, from: JSONEncoder().encode(cards))
        let outline = try ChapterOutline.read(book: review.book, chapter: review.book.chapters[0])
        let result = ChapterMaterials.make(outline: outline, cards: saved)
        XCTAssertEqual(result.sections.flatMap(\.cards).map(\.id), cards.items.map(\.id))
        let service = CloudService(root: "https://example.invalid", credentialID: UUID())
        let evidence = try OrganizationEvidence.make(outline: outline, materials: result, cards: saved,
                                                     supplements: false, service: service)
        XCTAssertNil(evidence)
        let input = OrganizationInput(book: review.book, chapter: review.book.chapters[0], cards: saved, supplements: false)
        XCTAssertEqual(input.content.cards.compactMap(\.acceptedSupplement), items)
        for item in items {
            do {
                _ = try await review.accepting(item, cards: saved, supplements: true)
                XCTFail("不得重复采纳")
            } catch OrganizationStoreError.outdated {}
        }
    }

    func testPartialDraftDoesNotChangeSuggestedPassageOrPreventAcceptance() async throws {
        let review = try await sample()
        let item = try XCTUnwrap(review.edition?.items.first)
        var cards = ChapterCards()
        let id = try cards.upsert(text("water", in: review.book), action: .mark(.green))
        cards.update(id) { $0.conversation.draft = "未发送的草稿" }
        cards.removeHighlight(id)

        let outline = try ChapterOutline.read(book: review.book, chapter: review.book.chapters[0])
        let evidence = try XCTUnwrap(OrganizationEvidence.make(
            outline: outline, materials: XCTUnwrap(review.edition).materials, cards: cards, supplements: true,
            service: CloudService(root: "https://example.invalid", credentialID: UUID())))
        XCTAssertEqual(evidence.input.sources.map(\.text), ["The water is clear.", "The air is clear."])
        XCTAssertTrue(evidence.input.sources.allSatisfy { $0.card == nil })
        let current = try await review.suggestionsAreCurrent(cards: cards)
        XCTAssertTrue(current)
        let accepted = try await review.accepting(item, cards: cards, supplements: true)
        XCTAssertEqual(accepted[id], cards[id])
        XCTAssertEqual(accepted.items.compactMap(\.acceptedSupplement), [item])
    }

    func testExactDraftReusesCardAndKeepsRemainingSuggestionAfterReopening() async throws {
        let review = try await sample()
        let first = try XCTUnwrap(review.edition?.items.first)
        let last = try XCTUnwrap(review.edition?.items.last)
        var record = ReaderRecord()
        record.revision = 1
        let id = try record.cards.upsert(text("The water is clear.", in: review.book), action: .mark(.green))
        record.cards.update(id) {
            $0.conversation.append(.assistant, text: CloudAnswer.insufficient.text, quote: $0.source.title)
            $0.conversation.draft = "保留原卡草稿"
        }
        record.cards.removeHighlight(id)
        _ = try await store.saveRecord(record, for: review.book.id)
        var expected = try XCTUnwrap(record.cards[id])
        expected.acceptedSupplement = first

        let cards = try await review.accepting(first, cards: record.cards, supplements: true)
        XCTAssertEqual(cards.items, [expected])
        var altered = cards
        altered.update(id) { $0.conversation.draft = "" }
        do {
            _ = try await store.commitReview(review, original: record, change: .supplement(first), accepted: altered)
            XCTFail("采纳不能覆盖原卡草稿")
        } catch OrganizationStoreError.outdated {}
        _ = try await store.commitReview(review, original: record, change: .supplement(first), accepted: cards)
        let reopened = try await ReaderStore(root: root).loadRecord(review.book.id)
        let saved = try XCTUnwrap(reopened?.cards)
        XCTAssertEqual(saved.items, [expected])
        XCTAssertEqual(review.visibleItems(cards: saved, supplements: true), [last])
        do {
            _ = try await review.accepting(first, cards: saved, supplements: true)
            XCTFail("不得重复采纳")
        } catch OrganizationStoreError.outdated {}
        let remaining = try await review.suggestionsAreCurrent(cards: saved)
        XCTAssertTrue(remaining)
        let both = try await review.accepting(last, cards: saved, supplements: true)
        XCTAssertEqual(both.items.compactMap(\.acceptedSupplement), [first, last])
    }

    func testHiddenForgedOrStaleSuggestionsDoNotCreateCards() async throws {
        let review = try await sample()
        let item = try XCTUnwrap(review.edition?.items.first)
        var forged = item
        forged.anchors[0].quote = "错误"
        var changed = ChapterCards()
        _ = try changed.upsert(text("Water", in: review.book), action: .mark(.yellow))
        var uncertain = ChapterCards()
        var source = try XCTUnwrap(item.anchors.first)
        source.needsReview = true
        uncertain.insert(ReadingCard(id: UUID(), source: .text(source), chat: .init(draft: "待核对")))
        for (suggestion, cards, enabled) in [(item, ChapterCards(), false), (forged, ChapterCards(), true),
                                             (item, changed, true), (item, uncertain, true)] {
            do {
                _ = try await review.accepting(suggestion, cards: cards, supplements: enabled)
                XCTFail("不可采纳")
            } catch OrganizationStoreError.outdated {}
        }
    }

    func testPreviewAndValidatedLocationsLeaveActiveBookAloneAndRejectDeletedCard() async throws {
        let review = try await sample()
        let second = try await library.importPDF(from: makeBook(lines: ["Different book"]).url)
        let preview = try await library.organizationBook(id: review.book.id, origin: review.archive.origin)
        XCTAssertEqual(preview.chapters, review.book.chapters)
        let current = try await library.current()
        XCTAssertEqual(current?.id, second.id)
        let source = try XCTUnwrap(review.edition?.materials.sections.first?.source)
        let heading = try XCTUnwrap(source.heading)
        let jump = try await review.destination(.section(source), cards: .init())
        XCTAssertEqual(jump, .source(.text(heading)))
        var wrong = heading
        wrong.rects[0].origin.x += 10
        let forged = ChapterOutline.Source(title: source.title, pages: source.pages, startOffset: source.startOffset,
                                           endOffset: nil, heading: wrong, depth: 1, needsReview: false)
        let item = try XCTUnwrap(review.edition?.items.first)
        let cards = try await review.accepting(item, cards: .init(), supplements: true)
        let card = try XCTUnwrap(cards.items.first)
        let valid = try await review.destination(.card(card), cards: cards)
        XCTAssertEqual(valid, .card(card.id, card.source))
        for location in [OrganizationReview.Location.section(forged), .passage(source, wrong), .card(card)] {
            do {
                _ = try await review.destination(location, cards: .init())
                XCTFail("错位、删卡后不能定位")
            } catch OrganizationStoreError.outdated {}
        }
    }

    private func sampleStroke(_ y: Int, seed: UInt32 = 37) -> PKStroke {
        let points = [40, 60, 80].map { x in
            PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        return PKStroke(ink: .init(.pen, color: .blue),
                        path: .init(controlPoints: points, creationDate: Date(timeIntervalSince1970: 1234567890)),
                        randomSeed: seed)
    }

    private func sampleInk(_ review: OrganizationReview, strokes: [PKStroke]? = nil) async throws -> InkCandidate {
        let page = PageKey(bookID: review.book.id, index: 0)
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 700, height: 800), rotation: 0)
        let drawing = PKDrawing(strokes: strokes ?? [sampleStroke(50)])
        let ink = InkPage(revision: 1, geometry: geometry, drawingData: drawing.dataRepresentation())
        _ = try await store.saveInk(ink, for: page)
        return try XCTUnwrap(ChapterInk.candidates(page: page, ink: ink, cards: .init(), ignored: []).first)
    }

    func testCreateAndAppendPreserveInkAndRejectStaleDuplicateOrWrongChapter() async throws {
        let review = try await sample()
        let copy = try await sampleInk(review)
        var cards = ChapterCards()
        let one = try cards.upsert(text("Air", in: review.book, page: 1), action: .mark(.yellow))
        let other = try cards.upsert(text("Other", in: review.book, page: 2), action: .mark(.green))
        let ink = try await store.loadInk(copy.page)
        let original = try XCTUnwrap(ink)
        let new = try review.accepting(copy, ink: original, cards: cards, text: "", target: nil)
        XCTAssertEqual(new.items.count, 3)
        XCTAssertNil(new.items.first?.attachments.first?.recognizedText)
        let appended = try review.accepting(copy, ink: original, cards: cards, text: "改字", target: cards[one])
        XCTAssertEqual(appended.items.count, 2)
        XCTAssertEqual(appended[one]?.attachments.first?.recognizedText, "改字")
        XCTAssertThrowsError(try review.accepting(copy, ink: original, cards: appended, text: "", target: nil))
        XCTAssertThrowsError(try review.accepting(copy, ink: original, cards: cards, text: "", target: cards[other]))
        let changed = InkPage(revision: 2, geometry: original.geometry, drawingData: original.drawingData)
        XCTAssertThrowsError(try review.accepting(copy, ink: changed, cards: cards, text: "", target: nil))
        var deleted = cards
        deleted.remove(one)
        XCTAssertThrowsError(try review.accepting(copy, ink: original, cards: deleted, text: "", target: cards[one]))
    }

    func testIgnoredStrokesCannotBridgeNewGroupsOrReachRecognitionAfterReload() async throws {
        let review = try await sample()
        let strokes = [sampleStroke(50), sampleStroke(56)]
        let candidate = try await sampleInk(review, strokes: strokes)
        let ink = try await store.loadInk(candidate.page)
        try await library.editOrganization(.ignore(candidate), in: review, ink: ink)

        let disk = try await BookLibrary(root: root).organizationArchive(for: review.book.id)
        let reopened = ReaderStore(root: root)
        // 两侧新笔相隔 22 pt，只有被忽略的两笔能把它们连成一组。
        let drawing = PKDrawing(strokes: strokes + [sampleStroke(42), sampleStroke(64)])
        let changed = InkPage(revision: 2, geometry: candidate.copy.geometry, drawingData: drawing.dataRepresentation())
        _ = try await reopened.saveInk(changed, for: candidate.page)
        let input = OrganizationInput(book: review.book, chapter: review.book.chapters[0], cards: .init(), supplements: false)
        let result = try await input.suggestions(store: reopened, ignored: disk.ignoredInkIDs) { copy in
            try PKDrawing(data: copy.drawingData).strokes.map { String(Int($0.path[0].location.y)) }.joined(separator: ",")
        }
        XCTAssertEqual(result.map(\.copy.recognizedText), ["42", "64"])
        let latest = OrganizationReview(book: review.book, archive: disk, pages: review.pages)
        let first = try XCTUnwrap(result.first)
        let cards = try latest.accepting(first, ink: changed, cards: .init(), text: "", target: nil)
        let copy = try XCTUnwrap(cards.items.first?.attachments.first)
        XCTAssertEqual(try PKDrawing(data: copy.drawingData).strokes.map { $0.path[0].location.y }, [42])
    }

    func testIgnoreSurvivesPartialErasureButDoesNotHideOverdrawOrOtherPagesAndBooks() async throws {
        let review = try await sample()
        let candidate = try await sampleInk(review)
        let ink = try await store.loadInk(candidate.page)
        try await library.editOrganization(.ignore(candidate), in: review, ink: ink)
        let disk = try await library.organizationArchive(for: review.book.id)
        var original = sampleStroke(50)
        original.mask = .init(rect: CGRect(x: 38, y: 47, width: 21, height: 6))
        let drawing = PKDrawing(strokes: [original, sampleStroke(50, seed: 38)])
        let changed = InkPage(revision: 2, geometry: candidate.copy.geometry, drawingData: drawing.dataRepresentation())
        func visibleSeeds(on page: PageKey) throws -> [UInt32] {
            let result = try ChapterInk.candidates(page: page, ink: changed, cards: .init(), ignored: disk.ignoredInkIDs)
            return try result.flatMap { try PKDrawing(data: $0.copy.drawingData).strokes.map(\.randomSeed) }
        }
        XCTAssertEqual(try visibleSeeds(on: candidate.page), [38])
        XCTAssertEqual(try visibleSeeds(on: PageKey(bookID: review.book.id, index: 1)), [37, 38])
        XCTAssertEqual(try visibleSeeds(on: PageKey(bookID: "other", index: 0)), [37, 38])
    }

    func testIgnoreAndExpansionMergeWithManualTitleWithoutWritingOCR() async throws {
        let review = try await sample()
        let copy = try await sampleInk(review)
        let section = try XCTUnwrap(review.edition?.materials.sections.first)
        try await library.editOrganization(.title(section, "我的标题"), in: review)
        try await library.editOrganization(.expanded(section, false), in: review)
        let ink = try await store.loadInk(copy.page)
        try await library.editOrganization(.ignore(copy), in: review, ink: ink, cards: .init())
        let disk = try await library.organizationArchive(for: review.book.id)
        let adjustment = disk.adjustment(for: section, in: try XCTUnwrap(review.edition).materials)
        XCTAssertEqual(adjustment, .init(title: "我的标题", expanded: false))
        XCTAssertTrue(disk.ignoredInkIDs.contains(copy.id))
        let loaded = OrganizationReview(book: review.book, archive: disk, pages: review.pages)
        XCTAssertThrowsError(try loaded.accepting(copy, ink: XCTUnwrap(ink), cards: .init(), text: "", target: nil))
        let reader = try await store.loadRecord(review.book.id)
        XCTAssertNil(reader)
    }
}

extension OrganizationAdoptionTests {
    func testCommitFailureCannotBeRetriedByReaderOrConsumeInk() async throws {
        let review = try await sample()
        let candidate = try await sampleInk(review)
        let failing = ReaderStore(root: root) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        do {
            _ = try await failing.commitReview(review, original: ReaderRecord(), change: .ink(candidate, text: "", target: nil))
            XCTFail("不应保存")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        let pending = await failing.hasPending
        XCTAssertFalse(pending)
        let failed = try await store.loadRecord(review.book.id)
        XCTAssertNil(failed)
        let committed = try await store.commitReview(review, original: ReaderRecord(),
                                                      change: .ink(candidate, text: "转写", target: nil))
        let loaded = try await store.loadRecord(review.book.id)
        XCTAssertEqual(loaded?.cards.items.first?.attachments.first?.recognizedText, "转写")
        XCTAssertEqual(committed.revision, 1)
        do {
            _ = try await store.commitReview(review, original: ReaderRecord(),
                                             change: .ink(candidate, text: "", target: nil))
            XCTFail("旧版本不能覆盖新卡")
        } catch OrganizationStoreError.outdated {}
    }

    func testOutputCatalogCountsChaptersAndDoesNotMakeAnotherBookCurrent() async throws {
        let review = try await sample()
        let first = try await library.organizationCatalog()
        XCTAssertEqual(first.single?.pages, 0..<2)
        let second = try await library.importPDF(from: makeBook(lines: ["Other book"]).url)
        let chapter = review.book.chapters[1]
        let index = try ChapterMaterials.make(outline: ChapterOutline.read(book: review.book, chapter: chapter), cards: .init())
        var disk = review.archive
        _ = disk.begin(index, version: "two", for: review.book, automatic: true, send: false)
        try await library.saveOrganization(disk, for: review.book)
        let many = try await library.organizationCatalog()
        XCTAssertNil(many.single)
        XCTAssertEqual(many.books.count, 1)
        XCTAssertEqual(many.books.first?.chapters.map(\.pages), [0..<2, 2..<3])
        let current = try await library.current()
        XCTAssertEqual(current?.id, second.id)
    }

    func testLiveProjectionIncludesAdoptedCardWithoutReusingDeletedCardFromHistory() async throws {
        let review = try await sample()
        let item = try XCTUnwrap(review.edition?.items.first)
        let cards = try await review.accepting(item, cards: .init(), supplements: true)
        let live = try await review.sections(cards: cards)
        XCTAssertEqual(live.first?.cards.map(\.id), cards.items.map(\.id))
        let index = try ChapterMaterials.make(outline: ChapterOutline.read(book: review.book, chapter: review.book.chapters[0]),
                                              cards: cards)
        var disk = review.archive
        let job = try XCTUnwrap(disk.begin(index, version: "v2", for: review.book, automatic: false, send: true))
        XCTAssertTrue(disk.finish(job, items: []))
        _ = disk.begin(try XCTUnwrap(review.edition?.materials), version: "v3", for: review.book, automatic: true, send: false)
        let old = OrganizationReview(book: review.book, archive: disk, pages: review.pages, previous: true)
        XCTAssertEqual(old.edition?.materials.sections.first?.cards.map(\.id), cards.items.map(\.id))
        let deleted = try await old.sections(cards: .init())
        XCTAssertTrue(deleted.flatMap(\.cards).isEmpty)
        XCTAssertFalse(old.canEdit)
    }
}

extension OrganizationAdoptionTests {
    func testClearingOCRSurvivesDiskAndManualReorganizationWithoutRestoringDiscardedText() async throws {
        let review = try await sample()
        let candidate = try await sampleInk(review)
        var copy = candidate.copy
        copy.recognizedText = "DISCARDED_OCR"
        let shown = InkCandidate(id: candidate.id, revision: candidate.revision, strokeIDs: candidate.strokeIDs, copy: copy)
        _ = try await store.commitReview(review, original: ReaderRecord(), change: .ink(shown, text: " ", target: nil))
        let loaded = try await store.loadRecord(review.book.id)
        let cards = try XCTUnwrap(loaded?.cards)
        let input = OrganizationInput(book: review.book, chapter: review.book.chapters[0], cards: cards, supplements: true)
        let service = CloudService(root: "https://example.invalid", credentialID: UUID())
        let prepared = try await input.prepare(service: service) { _ in "DISCARDED_OCR" }
        let evidence = try XCTUnwrap(prepared.evidence)
        let request = try OrganizationCloud.request(evidence, model: "model", key: "fixture")
        let body = try String(decoding: XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertFalse(body.contains("DISCARDED_OCR"))
        XCTAssertTrue(prepared.recognized.isEmpty)
        XCTAssertEqual(cards.items.first?.attachments.count, 1)
        XCTAssertNil(cards.items.first?.attachments.first?.recognizedText)
    }

    func testAdjustmentAfterAdoptionUsesSameSourceAndDoesNotReplaceSavedCardList() async throws {
        let review = try await sample()
        let item = try XCTUnwrap(review.edition?.items.first)
        let cards = try await review.accepting(item, cards: .init(), supplements: true)
        let live = try await review.sections(cards: cards)
        let section = try XCTUnwrap(live.first)
        XCTAssertFalse(section.cards.isEmpty)
        try await library.editOrganization(.title(section, "我改的标题"), in: review)
        try await library.editOrganization(.expanded(section, true), in: review)
        let disk = try await library.organizationArchive(for: review.book.id)
        let index = try XCTUnwrap(disk.record(for: review.pages)?.latest.materials)
        XCTAssertEqual(disk.adjustment(for: section, in: index), .init(title: "我改的标题", expanded: true))
        XCTAssertTrue(index.sections.first?.cards.isEmpty == true)
    }
}

extension OrganizationAdoptionTests {
    func testRemainingSuggestionsAreActionableOnlyUntilOtherSourceEdits() async throws {
        let review = try await sample()
        let first = try XCTUnwrap(review.edition?.items.first)
        var cards = try await review.accepting(first, cards: .init(), supplements: true)
        let remaining = try await review.suggestionsAreCurrent(cards: cards)
        XCTAssertTrue(remaining)
        let id = try XCTUnwrap(cards.items.first?.id)
        cards.update(id) { $0.note = "修改后需要重整" }
        let changed = try await review.suggestionsAreCurrent(cards: cards)
        XCTAssertFalse(changed)
        let last = try XCTUnwrap(review.edition?.items.last)
        do {
            _ = try await review.accepting(last, cards: cards, supplements: true)
            XCTFail("不得在内容变化后采纳旧版建议")
        } catch OrganizationStoreError.outdated {}
    }
}

extension OrganizationAdoptionTests {
    func testRenamedChapterReopensAdoptedSupplementAndNewInkWithoutPermittingOldWrites() async throws {
        let review = try await sample()
        let item = try XCTUnwrap(review.edition?.items.first)
        let cards = try await review.accepting(item, cards: .init(), supplements: true)
        let adopted = try await store.commitReview(review, original: .init(), change: .supplement(item), accepted: cards)
        let candidate = try await sampleInk(review)
        let saved = try await store.commitReview(review, original: adopted,
                                                 change: .ink(candidate, text: "已核对", target: nil))
        var draft = ChapterDraft(book: review.book)
        try draft.apply(.update(title: "本章新标题", firstPage: 1), at: 0)
        _ = try await library.saveChapters(draft, for: review.book)

        let opened = BookLibrary(root: root)
        let book = try await opened.open(id: review.book.id)
        let archive = try await opened.organizationArchive(for: book.id)
        let current = OrganizationReview(book: book, archive: archive, pages: review.pages)
        let record = try await current.previewRecord(in: ReaderStore(root: root))
        let latest = try XCTUnwrap(record?.cards)
        XCTAssertEqual(latest.items.count, 2)
        XCTAssertEqual(latest, saved.cards)
        let projected = try await current.sections(cards: latest)
        XCTAssertEqual(Set(projected.flatMap(\.cards).map(\.id)), Set(latest.items.map(\.id)))
        XCTAssertTrue(current.visibleItems(cards: latest, supplements: false).isEmpty)
        XCTAssertFalse(current.visibleItems(cards: latest, supplements: true).contains(item))
        for card in latest.items {
            let destination = try await current.destination(.card(card), cards: latest)
            XCTAssertEqual(destination, .card(card.id, card.source))
        }
        XCTAssertFalse(current.canEdit)
        do {
            _ = try await opened.checkedReview(current)
            XCTFail("仅改章名仍须重整后才能写入")
        } catch OrganizationStoreError.outdated {}
    }

    func testRenameOtherChapterRetainsAcceptedCardButRejectsStaleWrite() async throws {
        let review = try await sample()
        let item = try XCTUnwrap(review.edition?.items.first)
        let cards = try await review.accepting(item, cards: .init(), supplements: true)
        let adopted = try await store.commitReview(review, original: .init(), change: .supplement(item), accepted: cards)
        let id = try XCTUnwrap(adopted.cards.items.first?.id)
        var draft = ChapterDraft(book: review.book)
        try draft.apply(.update(title: "仅改下一章", firstPage: 3), at: 1)
        let updated = try await library.saveChapters(draft, for: review.book)
        let disk = try await library.organizationArchive(for: updated.id)
        let current = OrganizationReview(book: updated, archive: disk, pages: review.pages)
        let record = try await store.loadRecord(updated.id)
        var latest = try XCTUnwrap(record?.cards)
        _ = try latest.upsert(text("Other", in: updated, page: 2), action: .mark(.yellow))
        let sections = try await current.sections(cards: latest)
        XCTAssertEqual(sections.flatMap(\.cards).map(\.id), [id])
        XCTAssertFalse(current.visibleItems(cards: latest, supplements: true).contains(item))
        XCTAssertFalse(current.canEdit)
        do {
            _ = try await library.checkedReview(review)
            XCTFail("旧目录快照不得写入")
        } catch OrganizationStoreError.outdated {}
    }

    private func localReview(lines: [String]) async throws -> OrganizationReview {
        let original = try await library.importPDF(from: makeBook(lines: lines).url)
        var draft = ChapterDraft(book: original)
        try draft.apply(.update(title: "样章", firstPage: 1), at: 0)
        let book = try await library.saveChapters(draft, for: original)
        return try await saveLocalReview(book)
    }

    private func saveLocalReview(_ book: Book, cards: ChapterCards = .init()) async throws -> OrganizationReview {
        let outline = try ChapterOutline.read(book: book, chapter: book.chapters[0])
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        var archive = try await library.organizationArchive(for: book.id)
        _ = archive.begin(materials, version: "local", for: book, automatic: false, send: false)
        try await library.saveOrganization(archive, for: book)
        let saved = try await library.organizationArchive(for: book.id)
        return .init(book: book, archive: saved, pages: materials.pages)
    }

    func testConfirmingUnknownChapterKeepsUnverifiedMaterialReadable() async throws {
        try await checkChapterTransition(restoringAutomatic: false)
    }

    func testRestoringUnknownChapterKeepsVerifiedHeadingsReadable() async throws {
        try await checkChapterTransition(restoringAutomatic: true)
    }

    private func checkChapterTransition(restoringAutomatic: Bool) async throws {
        let pdf = try makeBook(lines: ["1.1 One\nFirst example.", "Second page.", "1.2 Two\nOther idea."])
        let automatic = try await library.importPDF(from: pdf.url)
        XCTAssertTrue(automatic.chapters[0].needsReview)
        var draft = ChapterDraft(book: automatic)
        try draft.apply(.update(title: "确认章节", firstPage: 1), at: 0)
        let original = restoringAutomatic ? try await library.saveChapters(draft, for: automatic) : automatic
        var record = ReaderRecord()
        let quote = try text("First example.", in: original)
        let id = record.cards.upsert(quote, action: .mark(.yellow))
        _ = try await store.saveRecord(record, for: original.id)
        let review = try await saveLocalReview(original, cards: record.cards)
        let saved = try XCTUnwrap(review.edition?.materials)
        XCTAssertEqual(saved.sections.count, restoringAutomatic ? 2 : 1)
        XCTAssertTrue(review.canEdit)

        if restoringAutomatic {
            draft = ChapterDraft(book: original)
            draft.reset()
        }
        let changed = try await library.saveChapters(draft, for: original)
        XCTAssertEqual(changed.chapters[0].needsReview, restoringAutomatic)
        let disk = try await library.organizationArchive(for: changed.id)
        let history = OrganizationReview(book: changed, archive: disk, pages: saved.pages)
        let loaded = try await history.previewRecord(in: store)
        let cards = try XCTUnwrap(loaded?.cards)
        let sections = try await history.sections(cards: cards)
        XCTAssertEqual(sections.map(\.source), saved.sections.map(\.source))
        XCTAssertEqual(sections.flatMap(\.cards).map(\.id), [id])
        for section in sections {
            let location = try await history.destination(.section(section.source), cards: cards)
            if restoringAutomatic {
                XCTAssertEqual(location, .source(.text(try XCTUnwrap(section.source.heading))))
            } else {
                XCTAssertEqual(location, .page(quote.page))
            }
        }
        let first = try XCTUnwrap(sections.first)
        let passage = try await history.destination(.passage(first.source, quote), cards: cards)
        XCTAssertEqual(passage, .source(.text(quote)))
        XCTAssertFalse(history.canEdit)
        do {
            try await library.editOrganization(.title(first, "不应写入"), in: history)
            XCTFail("切换章界核对状态后旧材料只能回看")
        } catch OrganizationStoreError.outdated {}
    }

    func testNewUnplacedInkSectionOnlyOpensTheLivePageWhileItsCardExists() async throws {
        let review = try await localReview(lines: ["2.1 One\nFirst example.\n2.2 Two\nSecond example.", "Last page."])
        let candidate = try await sampleInk(review)
        let saved = try await store.commitReview(review, original: .init(), change: .ink(candidate, text: "", target: nil))
        let sections = try await review.sections(cards: saved.cards)
        let source = try XCTUnwrap(sections.first(where: { !$0.cards.isEmpty })?.source)
        XCTAssertNil(source.heading)
        XCTAssertTrue(source.needsReview)
        let destination = try await review.destination(.section(source), cards: saved.cards)
        XCTAssertEqual(destination, .page(candidate.page))
        do {
            _ = try await review.destination(.section(source), cards: .init())
            XCTFail("已删除的待核对组不能作为原书小节")
        } catch OrganizationStoreError.outdated {}
    }

    func testSplitKeepsExactHistoricalHeadingAndQuoteButRejectsWrongSectionAndGeometry() async throws {
        let review = try await localReview(lines: ["2.1 One\nFirst example.", "A second paragraph.", "2.2 Two\nOther idea."])
        let source = try XCTUnwrap(review.edition?.materials.sections.first?.source)
        XCTAssertEqual(source.pages, 0..<2)
        let heading = try XCTUnwrap(source.heading)
        let quote = try text("First example.", in: review.book)
        var draft = ChapterDraft(book: review.book)
        try draft.apply(.split(title: "拆分后的章节", firstPage: 2), at: 0)
        let updated = try await library.saveChapters(draft, for: review.book)
        let disk = try await library.organizationArchive(for: updated.id)
        let history = OrganizationReview(book: updated, archive: disk, pages: review.pages)
        XCTAssertFalse(history.canEdit)
        for (location, anchor) in [(OrganizationReview.Location.section(source), heading), (.passage(source, quote), quote)] {
            do {
                let destination = try await history.destination(location, cards: .init())
                XCTAssertEqual(destination, .source(.text(anchor)))
            } catch { XCTFail("原书仍有逐行匹配的锚点 \(anchor.quote)") }
        }
        var wrong = quote
        wrong.rects[0].origin.x += 20
        for invalid in [wrong, try text("Other idea.", in: updated, page: 2)] {
            do {
                _ = try await history.destination(.passage(source, invalid), cards: .init())
                XCTFail("不能跳到错误小节或失配的锚点")
            } catch OrganizationStoreError.outdated {}
        }
    }

    func testUncertainCardCanRevealOnlyItsStableSourceAndNeverAnotherChapter() async throws {
        let review = try await sample()
        var anchor = try text("Water", in: review.book)
        anchor.needsReview = true
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .mark(.green))
        let shown = try XCTUnwrap(cards[id])
        let destination = try await review.destination(.card(shown), cards: cards)
        XCTAssertEqual(destination, .card(id, shown.source))
        let other = try text("Other", in: review.book, page: 2)
        cards.update(id) { $0.source = .text(other) }
        for target in [shown, try XCTUnwrap(cards[id])] {
            do {
                _ = try await review.destination(.card(target), cards: cards)
                XCTFail("移动的卡片不得通过旧章定位")
            } catch OrganizationStoreError.outdated {}
        }
    }
}

extension OrganizationAdoptionTests {
    func testDamagedRecordPreviewOnlyAllowsExplicitReadOnlySourceOpening() async throws {
        let review = try await sample()
        let other = try await library.importPDF(from: makeBook(lines: ["In progress"]).url)
        let file = review.book.url.deletingLastPathComponent().appending(path: "reader.json")
        let original = Data("invalid".utf8)
        try original.write(to: file, options: .atomic)
        let preview = try await review.previewRecord(in: store)
        let current = try await library.current()
        XCTAssertEqual(current?.id, other.id)
        XCTAssertNil(preview)
        let source = try XCTUnwrap(review.edition?.materials.sections.first?.source)
        let found = try await review.destination(.section(source), cards: .init())
        XCTAssertEqual(found, .source(.text(try XCTUnwrap(source.heading))))
        let open = try await library.open(.shelf(review.book.id), allowReadOnly: preview == nil) { [store] id in
            try await store.loadForOpening(id)
        }
        XCTAssertNil(open.record)
        XCTAssertEqual(open.book.id, review.book.id)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }
}

extension OrganizationAdoptionTests {
    func testReplacedInkCannotOpenFromOldSnapshot() async throws {
        let review = try await sample()
        let first = try await sampleInk(review).copy
        let second = try InkAttachment.copy(validatedStrokes: [sampleStroke(160)], page: first.page, geometry: first.geometry)
        var record = ReaderRecord()
        let cardID = try record.cards.upsert(text("Water", in: review.book), action: .mark(.yellow))
        let otherID = try record.cards.upsert(text("water", in: review.book), action: .mark(.green))
        record.cards.update(cardID) { $0.attachments = [first, second] }
        let old = OrganizationReview.Location.attachment(try XCTUnwrap(record.cards[cardID]), second)
        let original = try await review.destination(old, cards: record.cards)
        XCTAssertEqual(original, .source(.ink(second.page, second.region)))

        func rejectOldCopy(_ reason: String) async throws {
            do {
                _ = try await review.destination(old, cards: record.cards)
                XCTFail(reason)
            } catch OrganizationStoreError.outdated {}
        }
        record.cards.update(cardID) { $0.attachments.removeLast() }
        try await rejectOldCopy("已移除的第二份副本不能打开")
        record.cards.update(otherID) { $0.attachments = [second] }
        try await rejectOldCopy("同页另一张卡上的副本不能替代原卡")
        record.cards.update(otherID) { $0.attachments = [] }
        var replacement = second
        replacement.id = UUID()
        record.cards.update(cardID) { $0.attachments = [first, replacement] }
        try await rejectOldCopy("同位置新副本不能沿用旧入口")
        record.cards.update(cardID) { $0.attachments = [replacement] }
        let updated = try XCTUnwrap(record.cards[cardID])
        let current = try await review.destination(.attachment(updated, replacement), cards: record.cards)
        XCTAssertEqual(current, .source(.ink(replacement.page, replacement.region)))
        XCTAssertEqual(record.cards[cardID]?.attachments, [replacement])
    }
}

extension OrganizationAdoptionTests {
    func testSameWordAndHandwritingRequireOriginalCardAndChapter() async throws {
        let review = try await localReview(lines: ["1.1 One\nWater and Water."])
        let first = try text("Water", in: review.book)
        let last = try text("Water", in: review.book, options: .backwards)
        var cards = ChapterCards()
        let a = cards.upsert(first, action: .mark(.green))
        let b = cards.upsert(last, action: .mark(.blue))
        XCTAssertNotEqual(a, b)
        let candidate = try await sampleInk(review)
        let copy = candidate.copy
        let preview = try await review.destination(.candidate(candidate), cards: cards)
        XCTAssertEqual(preview, .source(.ink(copy.page, copy.region)))
        cards.update(b) { $0.attachments = [copy] }
        let shown = try XCTUnwrap(cards[b])
        let current = try await review.destination(.card(shown), cards: cards)
        XCTAssertEqual(current, .card(b, .text(last)))
        cards.update(b) { $0.source = .text(first) }
        cards.update(a) { $0.source = .text(last) }
        for target in [OrganizationReview.Location.card(shown), .attachment(shown, copy)] {
            do {
                _ = try await review.destination(target, cards: cards)
                XCTFail("同页同词的另一处不能冒充原选段")
            } catch OrganizationStoreError.outdated {}
        }
    }

    func testAttachmentAndItsOwningCardMustBothBeInTheChapter() async throws {
        let review = try await sample()
        let copy = try await sampleInk(review).copy
        let external = InkAttachment(page: .init(bookID: review.book.id, index: 2), region: copy.region,
                                     geometry: copy.geometry, drawingData: copy.drawingData)
        var cards = ChapterCards()
        let a = try cards.upsert(text("Water", in: review.book), action: .mark(.blue))
        let b = try cards.upsert(text("Other", in: review.book, page: 2), action: .mark(.green))
        cards.update(a) { $0.attachments = [external] }
        cards.update(b) { $0.attachments = [copy] }
        for (id, attachment) in [(a, external), (b, copy)] {
            let card = try XCTUnwrap(cards[id])
            do {
                _ = try await review.destination(.attachment(card, attachment), cards: cards)
                XCTFail("不得从本章跳到外章附件或外章原卡")
            } catch OrganizationStoreError.outdated {}
        }
    }

    func testMapTitleIsAtomicAndOnlyChangesTheOriginalTitle() async throws {
        let review = try await sample()
        var original = ReaderRecord()
        original.revision = 1
        let id = try original.cards.upsert(text("Water", in: review.book), action: .mark(.blue))
        let copy = try await sampleInk(review).copy
        original.cards.update(id) {
            $0.note = "  备注原样保留  "
            $0.conversation.append(.reader, text: "原问题", quote: "Water")
            $0.conversation.draft = "草稿"
            $0.attachments = [copy]
        }
        _ = try await store.saveRecord(original, for: review.book.id)
        var projected = try XCTUnwrap(original.cards[id])
        projected.chat = nil
        let change = OrganizationReview.Change.cardTitle(projected, "  新标题 \n")
        let failing = ReaderStore(root: root) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        do {
            _ = try await failing.commitReview(review, original: original, change: change)
            XCTFail("失败必须报告")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        let pending = await failing.hasPending
        XCTAssertFalse(pending)
        let untouched = try await store.loadRecord(review.book.id)
        XCTAssertEqual(untouched?.cards, original.cards)
        let saved = try await store.commitReview(review, original: original, change: change)
        var expected = original.cards
        expected.update(id) { $0.customTitle = "新标题" }
        XCTAssertEqual(saved.cards, expected)
        let reloaded = try await store.loadRecord(review.book.id)
        XCTAssertEqual(reloaded?.cards, expected)
        do {
            _ = try await store.commitReview(review, original: saved, change: .cardTitle(projected, "覆盖新题"))
            XCTFail("旧标题已被改动")
        } catch OrganizationStoreError.outdated {}
    }
}

extension OrganizationAdoptionTests {
    func testFreshSessionRejectsOldOutputLocationBeforeSwitchingBooks() async throws {
        let review = try await sample()
        let other = try await library.importPDF(from: makeBook(lines: ["Still reading"]).url)
        let reopened = BookLibrary(root: root)
        do {
            _ = try await reopened.organizationBook(id: review.book.id, origin: review.archive.origin)
            XCTFail("同一文件的旧会话不能直接跳转")
        } catch OrganizationStoreError.outdated {}
        let fresh = try await reopened.organizationArchive(for: review.book.id)
        let valid = try await reopened.organizationBook(id: review.book.id, origin: fresh.origin)
        XCTAssertEqual(valid.id, review.book.id)
        let current = try await reopened.current()
        XCTAssertEqual(current?.id, other.id)
    }
}

extension OrganizationAdoptionTests {
    func testRepairWithIdenticalFileDoesNotReactivateOldLocationAndDamagedPreviewStaysReadable() async throws {
        let review = try await sample()
        let id = review.book.id
        let chapterFile = review.book.url.deletingLastPathComponent().appending(path: "chapters.json")
        let valid = try Data(contentsOf: chapterFile)
        let damaged = Data("corrupt".utf8)
        try damaged.write(to: chapterFile, options: .atomic)
        let archive = try await library.organizationArchive(for: id)
        XCTAssertTrue(archive.isReadOnly)
        let book = try await library.organizationBook(id: id, origin: archive.origin)
        let preview = OrganizationReview(book: book, archive: archive, pages: review.pages)
        XCTAssertFalse(preview.canEdit)
        let source = try XCTUnwrap(preview.edition?.materials.sections.first?.source)
        let location = try await preview.destination(.section(source), cards: .init())
        XCTAssertEqual(location, .source(.text(try XCTUnwrap(source.heading))))
        XCTAssertEqual(try Data(contentsOf: chapterFile), damaged)

        try valid.write(to: chapterFile, options: .atomic)
        let repaired = try await library.organizationArchive(for: id)
        XCTAssertEqual(repaired.origin.chapterRevision, review.archive.origin.chapterRevision)
        for stale in [review.archive.origin, archive.origin] {
            do {
                _ = try await library.organizationBook(id: id, origin: stale)
                XCTFail("恢复原目录仍需重新核对旧会话")
            } catch OrganizationStoreError.outdated {}
        }
        let current = try await library.organizationBook(id: id, origin: repaired.origin)
        XCTAssertEqual(current.chapters, review.book.chapters)
    }
}
