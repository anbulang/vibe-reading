import XCTest
import PDFKit
@testable import VibeReading

@MainActor
final class ChapterMaterialsTests: CloudPDFTestCase {
    private func project(_ book: Book, _ cards: ChapterCards = ChapterCards()) throws -> ChapterMaterials {
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        return ChapterMaterials.make(outline: outline, cards: cards)
    }

    private func copy(_ book: Book, page: Int) -> InkAttachment {
        let crop = CGRect(x: 0, y: 0, width: 700, height: 800)
        return InkAttachment(page: PageKey(bookID: book.id, index: page),
                             region: CGRect(x: 100, y: 600, width: 80, height: 40),
                             geometry: .init(canvasToPage: .identity, crop: crop, rotation: 0),
                             drawingData: Data("ink-private".utf8))
    }

    func testEightSectionsAndThreePersonalBranches() throws {
        let book = try makeBook(lines: (1...8).map { "2.\($0) Topic \($0)\nObservation \($0)." })
        var cards = ChapterCards()
        let second = try text("Observation 2", in: book, page: 1)
        let mark = cards.upsert(second, action: .mark(.yellow))
        cards.update(mark) { $0.note = "private-note" }
        XCTAssertEqual(cards.upsert(second, action: .mark(.green)), mark)
        let question = try cards.upsert(text("Observation 5", in: book, page: 4), action: .explain)
        cards.update(question) {
            $0.conversation.append(.reader, text: "private-question", quote: "Observation 5")
            $0.conversation.draft = "private-draft"
        }
        let ink = copy(book, page: 5)
        let handwritten = ReadingCard(id: UUID(), source: .ink(ink.page, ink.region), inkCopies: [ink])
        cards.insert(handwritten)
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.count, 8)
        XCTAssertEqual(result.sections.filter(\.expanded).count, 3)
        XCTAssertEqual(result.sections.flatMap(\.cards).map(\.id), [mark, question, handwritten.id])
        XCTAssertEqual(result.sections.last(where: \.expanded)?.cards.first?.attachmentIDs, [ink.id])
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        for (index, section) in result.sections.enumerated() {
            XCTAssertEqual(section.source.pages, index..<(index + 1))
            XCTAssertEqual(section.source.title, "2.\(index + 1) Topic \(index + 1)")
            XCTAssertTrue(try XCTUnwrap(section.source.heading).canLocate(in: pdf, bookID: book.id))
        }
        let unchanged = try project(book)
        XCTAssertEqual(unchanged.sections.map(\.id), result.sections.map(\.id))
        XCTAssertFalse(unchanged.sections.contains(where: \.expanded))
        let data = try JSONEncoder().encode(result)
        XCTAssertEqual(try JSONDecoder().decode(ChapterMaterials.self, from: data), result)
        let serialized = String(decoding: data, as: UTF8.self)
        for secret in ["private", "Observation", ink.drawingData.base64EncodedString(), book.url.path] {
            XCTAssertFalse(serialized.contains(secret))
        }
    }

    func testSamePageBoundariesKeepIntroAndLastParagraph() throws {
        let book = try makeBook(lines: ["Preface.\n2.1 First\nFirst body.\n2.2 Last\nLast body."])
        var cards = ChapterCards()
        let intro = try cards.upsert(text("Preface", in: book), action: .mark(.pink))
        let first = try cards.upsert(text("First body", in: book), action: .mark(.green))
        let last = try cards.upsert(text("Last body", in: book), action: .mark(.yellow))
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.map { $0.source.title }, ["控制", "2.1 First", "2.2 Last"])
        XCTAssertEqual(result.sections.map { $0.cards.map(\.id) }, [[intro], [first], [last]])
        XCTAssertTrue(try XCTUnwrap(result.sections.first).source.needsReview)
        XCTAssertEqual(Set(result.sections.map(\.id)).count, 3)
    }

    private func indexedBook(_ lines: [String], entries: [(String, Int?)]) throws -> Book {
        let original = try makeBook(lines: lines)
        let source = try XCTUnwrap(PDFDocument(url: original.url))
        let document = PDFDocument()
        for i in 0..<source.pageCount { document.insert(try XCTUnwrap(source.page(at: i)), at: i) }
        let root = PDFOutline()
        document.outlineRoot = root
        let chapter = PDFOutline()
        chapter.label = "Control"
        chapter.destination = try PDFDestination(page: XCTUnwrap(document.page(at: 0)), at: .zero)
        root.insertChild(chapter, at: 0)
        for (index, entry) in entries.enumerated() {
            let child = PDFOutline()
            child.label = entry.0
            if let page = entry.1 {
                child.destination = try PDFDestination(page: XCTUnwrap(document.page(at: page)), at: .zero)
            }
            chapter.insertChild(child, at: index)
        }
        let file = folder.appending(path: UUID().uuidString + ".pdf")
        XCTAssertTrue(document.write(to: file))
        let saved = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertEqual(saved.outlineRoot?.child(at: 0)?.numberOfChildren, entries.count)
        return Book(id: try BookLibrary.digest(file), url: file, title: original.title,
                    chapters: ChapterIndex.chapters(in: saved), pageCount: saved.pageCount)
    }

    func testChildBookmarksTakePrecedenceOverNumberedLinesAndKeepDistinctRepeatedTitles() throws {
        let book = try indexedBook(["Methods\n2.1 A\n2.2 B", "Methods\nEnd."],
                                   entries: [("Methods", 0), ("Methods", 1)])
        let result = try project(book)
        XCTAssertEqual(result.sections.map { $0.source.title }, ["Methods", "Methods"])
        XCTAssertEqual(result.sections.compactMap { $0.source.heading?.page.index }, [0, 1])
        XCTAssertEqual(Set(result.sections.map(\.id)).count, 2)
    }

    func testAmbiguousOrAbsentBookmarkTextNeverInventsPosition() throws {
        let book = try indexedBook(["Methods\nNotes\nMethods\nEnd."], entries: [("Methods", 0), ("Unknown", 0)])
        let result = try project(book)
        let source = try XCTUnwrap(result.sections.first?.source)
        XCTAssertEqual(result.sections.count, 1)
        XCTAssertTrue(source.needsReview)
        XCTAssertNil(source.heading)
        XCTAssertEqual(source.pages, 0..<1)
    }

    func testUncertainChapterAndUnreadablePageKeepLocalMaterialWithoutClaimingCoverage() throws {
        var book = try makeBook(lines: ["2.1 First\nFirst body.", "", "2.2 Last\nLast body."])
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Last body", in: book, page: 2), action: .mark(.green))
        let partial = try project(book, cards)
        XCTAssertTrue(partial.sections.contains { $0.source.pages.contains(1) && $0.source.needsReview })
        book.chapters[0].needsReview = true
        let result = try project(book, cards)
        XCTAssertFalse(result.chapterVerified)
        XCTAssertEqual(result.sections.flatMap(\.cards).map(\.id), [mark])
        XCTAssertTrue(result.sections.allSatisfy { $0.source.needsReview })
    }

    func testChangedFileOrStaleChapterCannotBeReadAsCurrent() throws {
        let book = try makeBook(lines: ["Chapter", "Appendix"])
        XCTAssertThrowsError(try ChapterOutline.read(book: book, chapter: Chapter(title: "控制", pages: 0..<1)))
        let replacement = try makeBook(lines: ["Other", "Pages"])
        try Data(contentsOf: replacement.url).write(to: book.url)
        XCTAssertThrowsError(try project(book))
    }

    func testMovedAnchorNeverAttachesToIdenticalWordsInAnotherSection() throws {
        let book = try makeBook(lines: ["2.1 First\nSame\n2.2 Second\nSame"])
        var cards = ChapterCards()
        var stale = try text("Same", in: book)
        stale.rects[0].origin.x += 50
        let id = cards.upsert(stale, action: .mark(.green))
        let other = try makeBook(lines: ["Same"])
        _ = try cards.upsert(text("Same", in: other), action: .mark(.green))
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.flatMap(\.cards).map(\.id), [id])
        let branch = try XCTUnwrap(result.sections.first(where: \.expanded))
        XCTAssertTrue(branch.source.needsReview)
        XCTAssertTrue(try XCTUnwrap(branch.cards.first).needsReview)
        XCTAssertNil(branch.source.heading)
    }

    func testDraftAndPlaceholderAloneDoNotExpandButUnansweredReaderDoes() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha\n2.2 Last\nBeta"])
        var cards = ChapterCards()
        let first = try cards.upsert(text("Alpha", in: book), action: .explain)
        cards.update(first) {
            $0.conversation.draft = "private"
            $0.conversation.append(.assistant, text: LocalExplanation.missingExcerpt, quote: "Alpha")
        }
        let second = try cards.upsert(text("Beta", in: book), action: .explain)
        cards.update(second) {
            $0.conversation.append(.reader, text: "Why?", quote: "Beta")
            $0.conversation.append(.assistant, text: LocalExplanation.missingAnswer, quote: "Beta")
        }
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.flatMap(\.cards).map(\.id), [second])
        let item = try XCTUnwrap(result.sections.last?.cards.first)
        XCTAssertEqual(item.unansweredIDs, [try XCTUnwrap(cards[second]?.conversation.messages.first?.id)])
    }
}

extension ChapterMaterialsTests {
    private func ask(_ question: String?, _ reply: ConversationReply.Result, action: CloudAction? = nil,
                     cards: inout ChapterCards, id: UUID, origin: CloudOrigin) throws {
        var card = try XCTUnwrap(cards[id])
        if let question { card.conversation.draft = question }
        let request = try XCTUnwrap(card.conversation.startCloud(cardID: id, origin: origin,
                                                                action: action ?? (question == nil ? .explain : .draft)))
        cards.update(id) { $0 = card }
        XCTAssertTrue(cards.receive(.init(request: request, result: reply)))
    }

    private func origin(_ book: Book, _ anchor: TextAnchor) -> CloudOrigin {
        .init(source: .init(book: book, anchor: anchor), service: .init(root: "https://books.invalid", credentialID: UUID()))
    }

    func testAllTurnsKeepAbandonedAndInsufficientQuestionsSeparateFromSuccessfulRetry() throws {
        let book = try makeBook(lines: ["Alpha"])
        let anchor = try text("Alpha", in: book)
        let source = origin(book, anchor)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .explain)
        let answer = ConversationReply.Result.answer(.explanation(text: "private-answer", sources: [anchor]))
        try ask(nil, answer, cards: &cards, id: id, origin: source)
        try ask("First?", .failure(.interrupted), cards: &cards, id: id, origin: source)
        cards.update(id) { $0.conversation.abandonRetry() }
        try ask("Second?", .failure(.interrupted), cards: &cards, id: id, origin: source)
        try ask(nil, answer, action: .retry, cards: &cards, id: id, origin: source)
        try ask("Third?", .answer(.insufficient), cards: &cards, id: id, origin: source)
        for i in 4...10 { try ask("Follow-up \(i)?", answer, cards: &cards, id: id, origin: source) }
        let history = try XCTUnwrap(cards[id]?.conversation.messages)
        let result = try project(book, cards)
        let item = try XCTUnwrap(result.sections.first?.cards.first)
        XCTAssertEqual(item.messages.map(\.id), history.filter { $0.text != CloudAnswer.insufficient.text }.map(\.id))
        XCTAssertEqual(item.unansweredIDs, [history[1].id, history[4].id])
        XCTAssertNil(item.messages.first?.questionID)
        XCTAssertEqual(item.messages.first { $0.id == history[3].id }?.questionID, history[2].id)
        XCTAssertTrue(item.messages.compactMap(\.correctionOf).isEmpty)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("private-answer"))
    }

    func testExplicitCorrectionKeepsOldAnswerAndUnclearCorrectionNeedsReview() throws {
        let book = try makeBook(lines: ["Alpha"])
        let anchor = try text("Alpha", in: book)
        let source = origin(book, anchor)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .explain)
        for reply in ["十二度。", "更正上一条回答：十三度。", "更正：十五度。"] {
            try ask("多少度？", .answer(.explanation(text: reply, sources: [anchor])), cards: &cards, id: id, origin: source)
        }
        let history = try XCTUnwrap(cards[id]?.conversation.messages)
        let messages = try XCTUnwrap(project(book, cards).sections.first?.cards.first?.messages)
        XCTAssertEqual(messages.map(\.id), history.map(\.id))
        XCTAssertEqual(messages.compactMap(\.correctionOf), [history[1].id])
        XCTAssertTrue(try XCTUnwrap(messages.last).needsReview)
    }

    func testSplitExcludesOldAnswersAndCopiesEvenWhenCitationStaysInCurrentChapter() throws {
        var book = try makeBook(lines: ["Alpha", "Other"])
        let anchor = try text("Alpha", in: book)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .explain)
        let local = copy(book, page: 0), remote = copy(book, page: 1)
        cards.update(id) { $0.attachments = [local, remote] }
        _ = try cards.upsert(text("Other", in: book, page: 1), action: .mark(.yellow))
        for citation in [anchor, try text("Other", in: book, page: 1)] {
            try ask("旧问题", .answer(.explanation(text: "旧答", sources: [citation])),
                    cards: &cards, id: id, origin: origin(book, anchor))
        }
        book.chapters = [Chapter(title: "控制", pages: 0..<1), Chapter(title: "附录", pages: 1..<2)]
        let items = try project(book, cards).sections.flatMap(\.cards)
        XCTAssertEqual(items.map(\.id), [id])
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.attachmentIDs, [local.id])
        XCTAssertEqual(item.messages.count, 4)
        XCTAssertTrue(item.messages.allSatisfy(\.needsReview))
        XCTAssertEqual(item.unansweredIDs.count, 2)
    }
}

extension ChapterMaterialsTests {
    func testMixedBookmarkDamageKeepsUniqueHeadingWithoutAssigningUncertainCard() throws {
        let book = try indexedBook(["Methods\nNotes\nNotes\nEnd."],
                                   entries: [("Methods", 0), ("Notes", 0)])
        var cards = ChapterCards()
        let mark = try cards.upsert(text("End", in: book), action: .mark(.pink))
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.compactMap { $0.source.heading?.quote }, ["Methods"])
        let section = try XCTUnwrap(result.sections.first(where: \.expanded))
        XCTAssertTrue(section.source.needsReview)
        XCTAssertEqual(section.cards.map(\.id), [mark])
    }

    func testQuantitiesAndRunningHeadersDoNotCreateSpuriousSections() throws {
        let book = try makeBook(lines: ["2.5 kg\nTemperature.", "2.5 kg\nHumidity."])
        let result = try project(book)
        XCTAssertEqual(result.sections.map { $0.source.pages }, [0..<2])
        XCTAssertNil(result.sections.first?.source.heading)
        XCTAssertTrue(try XCTUnwrap(result.sections.first).source.needsReview)
    }

    func testUnverifiedReplyBreaksCorrectionChainAndOfflineExampleKeepsItsKind() throws {
        let book = try makeBook(lines: ["Alpha\nBeta"])
        let anchor = try text("Alpha", in: book)
        let source = origin(book, anchor)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .explain)
        try ask(nil, .answer(.explanation(text: "十二度。", sources: [anchor])), cards: &cards, id: id, origin: source)
        try ask("什么情况？", .answer(.insufficient), cards: &cards, id: id, origin: source)
        try ask("有错误吗？", .answer(.explanation(text: "更正上一条回答：十三度。", sources: [anchor])),
                cards: &cards, id: id, origin: source)
        let other = try cards.upsert(text("Beta", in: book), action: .explain)
        cards.update(other) { $0.conversation.append(.assistant, text: "示例解释", quote: "Beta") }
        let items = try project(book, cards).sections.flatMap(\.cards)
        let last = try XCTUnwrap(items.first { $0.id == id }?.messages.last)
        XCTAssertNil(last.correctionOf)
        XCTAssertTrue(last.needsReview)
        XCTAssertEqual(items.first { $0.id == other }?.messages.first?.kind, .example)
    }
}

extension ChapterMaterialsTests {
    func testReaderCanExplicitlyCorrectAnAnswerWithoutChangingOriginalSpeaker() throws {
        let book = try makeBook(lines: ["Alpha"])
        let anchor = try text("Alpha", in: book)
        let source = origin(book, anchor)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .explain)
        try ask(nil, .answer(.explanation(text: "十二度。", sources: [anchor])), cards: &cards, id: id, origin: source)
        try ask("更正上一条回答：十五度。", .failure(.interrupted), cards: &cards, id: id, origin: source)
        let item = try XCTUnwrap(project(book, cards).sections.first?.cards.first)
        XCTAssertEqual(item.messages.map(\.kind), [.answer, .question])
        let original = try XCTUnwrap(cards[id]?.conversation.messages.first?.id)
        XCTAssertEqual(item.messages.last?.correctionOf, original)
        XCTAssertEqual(item.unansweredIDs, [try XCTUnwrap(cards[id]?.conversation.messages.last?.id)])
    }
}

extension ChapterMaterialsTests {
    func testMissingChildDestinationDoesNotExtendPreviousSectionAcrossPages() throws {
        let book = try indexedBook(["Methods\nNotes.", "Results\nConclusion.", "Review\nSummary."],
                                   entries: [("Methods", 0), ("Results", nil), ("Review", 2)])
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        XCTAssertNil(try XCTUnwrap(pdf.outlineRoot?.child(at: 0)?.child(at: 1)).destination)
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Conclusion", in: book, page: 1), action: .mark(.green))
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.compactMap { $0.source.heading?.quote }, ["Methods", "Review"])
        let section = try XCTUnwrap(result.sections.first(where: \.expanded))
        XCTAssertEqual(section.cards.map(\.id), [mark])
        XCTAssertNil(section.source.heading)
        XCTAssertTrue(section.source.needsReview)
        XCTAssertFalse(try XCTUnwrap(result.sections.last { $0.source.title == "Review" }).source.needsReview)
    }

    func testDuplicateAndDescendingSectionNumbersAreNotIndependentHeadingEvidence() throws {
        for lines in [["2.5 kg", "2.5 m"], ["2.2 Second", "2.1 First"], ["第二节 对照", "第一节 观察"]] {
            let book = try makeBook(lines: lines)
            let sections = try project(book).sections
            XCTAssertTrue(sections.allSatisfy { $0.source.needsReview && $0.source.heading == nil }, "\(lines)")
            XCTAssertEqual(sections.flatMap { Array($0.source.pages) }, [0, 1])
        }
    }

    func testDiscardedDuplicateNumbersCannotCorroborateOneRemainingQuantity() throws {
        let book = try makeBook(lines: ["2.5 kg", "2.5 kg", "2.6 m\nHeight."])
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Height", in: book, page: 2), action: .mark(.yellow))
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.map { $0.source.pages }, [0..<3])
        let branch = try XCTUnwrap(result.sections.first(where: \.expanded))
        XCTAssertNil(branch.source.heading)
        XCTAssertTrue(branch.source.needsReview)
        XCTAssertEqual(branch.cards.map(\.id), [mark])
    }

    func testOrderedChineseHeadingsCanBeLocatedAfterReadingSectionNumbers() throws {
        let book = try makeBook(lines: ["第九节 观察", "第十节 对照"])
        let result = try project(book)
        XCTAssertEqual(result.sections.compactMap { $0.source.heading?.page.index }, [0, 1])
    }

    func testRepeatedNumberedTitleInterruptsPreviousSectionUntilVerifiedNextHeading() throws {
        let book = try makeBook(lines: ["2.1 First\nStart.", "2.2 Repeated\nMid.", "2.2 Repeated\nAgain.", "2.3 Last\nEnd."])
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Again", in: book, page: 2), action: .mark(.yellow))
        let result = try project(book, cards)
        XCTAssertEqual(result.sections.compactMap { $0.source.heading?.quote }, ["2.1 First", "2.3 Last"])
        XCTAssertEqual(result.sections.first?.source.pages, 0..<1)
        let section = try XCTUnwrap(result.sections.first(where: \.expanded))
        XCTAssertTrue(section.source.needsReview)
        XCTAssertEqual(section.cards.map(\.id), [mark])
    }

    func testOrdinaryQuestionAboutCorrectionStillLinksToItsVerifiedAnswer() throws {
        let book = try makeBook(lines: ["Alpha"])
        let anchor = try text("Alpha", in: book)
        let source = origin(book, anchor)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .explain)
        let reply = ConversationReply.Result.answer(.explanation(text: "纠正误差需要校准。", sources: [anchor]))
        try ask(nil, reply, cards: &cards, id: id, origin: source)
        try ask("纠正误差的原理是什么？", reply, cards: &cards, id: id, origin: source)
        let item = try XCTUnwrap(project(book, cards).sections.first?.cards.first)
        let reader = try XCTUnwrap(cards[id]?.conversation.messages.first { $0.role == .reader })
        XCTAssertEqual(item.messages.last?.questionID, reader.id)
        XCTAssertTrue(item.unansweredIDs.isEmpty)
        XCTAssertTrue(item.messages.allSatisfy { !$0.needsReview && $0.correctionOf == nil })
    }
}

extension ChapterMaterialsTests {
    func testAmbiguousReaderCorrectionDoesNotInvalidateItsOwnVerifiedAnswer() throws {
        let book = try makeBook(lines: ["Alpha"])
        let anchor = try text("Alpha", in: book)
        let source = origin(book, anchor)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .explain)
        try ask("更正：温度应该是十五度，判断的依据是什么？", .answer(.explanation(text: "原文给出了测量值。", sources: [anchor])),
                cards: &cards, id: id, origin: source)
        let item = try XCTUnwrap(project(book, cards).sections.first?.cards.first)
        let reader = try XCTUnwrap(item.messages.first)
        XCTAssertTrue(reader.needsReview)
        XCTAssertNil(reader.correctionOf)
        XCTAssertEqual(item.messages.last?.questionID, reader.id)
        XCTAssertTrue(item.unansweredIDs.isEmpty)
    }
}
