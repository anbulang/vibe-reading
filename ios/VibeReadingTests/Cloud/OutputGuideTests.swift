import XCTest
@testable import VibeReading

@MainActor
final class OutputGuideTests: CloudPDFTestCase {
    func testGuidedSpeechSeparatesRepeatedWordsWithoutExposingAnswers() throws {
        let book = try makeBook(lines: ["2.1 Start\nAlpha beta Alpha."])
        var cards = ChapterCards()
        let second = try cards.upsert(text("Alpha", in: book, options: .backwards), action: .mark(.yellow))
        let first = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        for id in [first, second] {
            cards.update(id) {
                $0.conversation.append(.assistant, text: "隐藏答案", quote: nil)
                $0.conversation.draft = "隐藏草稿"
            }
        }
        let guide = try makeGuide(book, cards: cards)
        for (index, id) in [first, second].enumerated() {
            let spoken = guide.spokenClue(id)
            XCTAssertTrue(spoken.hasPrefix("第 1 页 · 本页第 \(index + 1) 处"), spoken)
            XCTAssertTrue(spoken.contains("Alpha"))
            XCTAssertFalse(spoken.contains("隐藏"))
        }
    }

    func testSpokenSourcesFollowTheClueEvenWhenAnExcerptHasInkAndAQuestion() throws {
        let passage = "Alpha beta gamma delta epsilon zeta secret."
        let book = try makeBook(lines: ["2.1 First\n" + passage + " Alpha."])
        var cards = ChapterCards()
        let id = try cards.upsert(text(passage, in: book), action: .mark(.green))
        let other = try cards.upsert(text("Alpha", in: book, options: .backwards), action: .mark(.green))
        let rect = CGRect(x: 1, y: 1, width: 12, height: 12)
        cards.update(id) {
            $0.attachments = [InkAttachment(page: $0.source.page, region: rect,
                geometry: .init(canvasToPage: .identity, crop: rect, rotation: 0),
                drawingData: Data([1]), recognizedText: "隐藏识别")]
            $0.note = "隐藏备注"
            $0.customTitle = "隐藏的标题"
            $0.conversation.append(.reader, text: "隐藏旧问", quote: passage)
            $0.conversation.append(.reader, text: "为什么\n写出来", quote: passage)
            $0.conversation.append(.assistant, text: "隐藏答案", quote: passage)
            $0.conversation.draft = "隐藏草稿"
        }
        cards.update(other) { $0.customTitle = "为什么 写出来" }

        let guide = try makeGuide(book, cards: cards)
        let prompt = try XCTUnwrap(guide.cardClue(id))
        XCTAssertEqual(prompt.source, .question)
        XCTAssertEqual(prompt.page, 1)
        XCTAssertEqual(prompt.text, "为什么 写出来")
        XCTAssertEqual(prompt.spoken, guide.spokenClue(id))
        XCTAssertEqual(guide.cardClue(other)?.source, .excerptTitle)
        XCTAssertEqual(guide.clue(id), "为什么 写出来")
        XCTAssertEqual(guide.clue(other), "为什么 写出来")
        XCTAssertTrue(guide.spokenClue(id).contains("我的提问"), guide.spokenClue(id))
        XCTAssertTrue(guide.spokenClue(other).contains("我的标题"), guide.spokenClue(other))
        XCTAssertTrue(guide.spokenClue(id).contains("本页第 1 处"))
        XCTAssertTrue(guide.spokenClue(other).contains("本页第 2 处"))
        for word in ["隐藏", "Alpha", "secret"] {
            XCTAssertFalse(guide.spokenClue(id).contains(word))
        }
    }

    func testShortCluesAndAdoptedAIRevealNeitherRemainderNorAnswer() throws {
        let passage = "Alpha beta gamma delta epsilon zeta secret."
        let book = try makeBook(lines: ["2.1 First\n" + passage, "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let first = try cards.upsert(text(passage, in: book), action: .mark(.green))
        let anchor = try text("Beta", in: book, page: 1)
        let last = cards.upsert(anchor, action: .explain)
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let supplement = OrganizationItem(kind: .supplement, sectionID: try XCTUnwrap(outline.sources.last?.id),
                                          title: "隐藏 AI 标题", summary: "隐藏摘要", anchors: [anchor])
        cards.update(last) {
            $0.acceptedSupplement = supplement
            $0.customTitle = "隐藏的个人标题"
            $0.conversation.append(.reader, text: "隐藏的问题", quote: nil)
        }
        let guide = try makeGuide(book, cards: cards)
        XCTAssertEqual(guide.cardClue(first)?.source, .excerpt)
        XCTAssertEqual(guide.clue(first), "Alpha beta gamma…")
        XCTAssertFalse(guide.spokenClue(first).contains("delta"))
        XCTAssertEqual(guide.candidates, [first])
        let ai = try XCTUnwrap(guide.cardClue(last))
        XCTAssertEqual(ai.source, .accepted)
        XCTAssertEqual(ai.page, 2)
        XCTAssertEqual(ai.text, "AI 补充")
        XCTAssertTrue(ai.spoken.contains("已采纳"))
        XCTAssertFalse(ai.spoken.contains("隐藏"))
        XCTAssertFalse(ai.spoken.contains("Beta"))
        XCTAssertNil(guide.cardClue(UUID()))
    }

    private func makeGuide(_ book: Book, cards: ChapterCards = .init()) throws -> OutputGuide {
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        _ = archive.begin(materials, version: "v1", for: book, automatic: false, send: false)
        let review = OrganizationReview(book: book, archive: archive, pages: materials.pages)
        return OutputGuide(snapshot: .init(review: review, cards: cards, sections: materials.sections,
                           active: true, recordUnavailable: false, outdated: false, suggestionsCurrent: true))
    }

    func testPersonalInkBeatsHighlightAndNoAnswerLeaks() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha beta gamma delta epsilon zeta secret.", "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Alpha beta gamma delta epsilon zeta secret.", in: book), action: .mark(.yellow))
        let ink = try cards.upsert(text("Beta", in: book, page: 1), action: .mark(.green))
        let rect = CGRect(x: 1, y: 1, width: 12, height: 12)
        cards.update(ink) {
            $0.attachments = [InkAttachment(page: .init(bookID: book.id, index: 1), region: rect,
                geometry: .init(canvasToPage: .identity, crop: rect, rotation: 0),
                drawingData: Data([1]), recognizedText: "识别内容")]
            $0.note = "完整的答案"
            $0.conversation.append(.reader, text: "步长变成 2 呢？", quote: nil)
            $0.conversation.append(.assistant, text: "不可泄露的答案", quote: nil)
            $0.conversation.draft = "未发送"
        }
        let guide = try makeGuide(book, cards: cards)
        XCTAssertEqual(guide.first, ink)
        XCTAssertEqual(guide.next(after: ink), mark)
        XCTAssertFalse(guide.map.canEdit)
        XCTAssertTrue(guide.clue(ink).contains("步长"))
        for word in ["识别内容", "答案", "未发送", "secret"] {
            XCTAssertFalse(guide.clue(ink).contains(word))
            XCTAssertFalse(guide.clue(mark).contains(word))
        }
        let hint = guide.hint(ink)
        XCTAssertTrue(guide.matches(hint))
        cards.update(ink) { $0.note = "修改过" }
        XCTAssertFalse(try makeGuide(book, cards: cards).matches(hint))
        cards.remove(ink)
        let refreshed = try makeGuide(book, cards: cards)
        XCTAssertFalse(refreshed.matches(hint))
        XCTAssertNil(refreshed.restored(ink))
        XCTAssertEqual(refreshed.first, mark)
    }

    func testNoPersonalCardUsesTopicAndLayoutClamps() throws {
        let guide = try makeGuide(makeBook(lines: ["2.1 First\nAlpha."]))
        XCTAssertNil(guide.first)
        XCTAssertEqual(guide.clue(nil), guide.map.title)
        XCTAssertTrue(guide.matches(guide.hint(nil)))
        XCTAssertEqual(OutputLayout(width: 1000, ratio: 0.45).left, 450, accuracy: 0.1)
        XCTAssertLessThanOrEqual(OutputLayout(width: 1000, ratio: 1).left, 600)
        XCTAssertGreaterThanOrEqual(OutputLayout(width: 900, ratio: -1).left, 280)
        XCTAssertEqual(OutputLayout(width: 500, ratio: 0.4).left, 0)
    }

    func testMapPositionAfterNarrowWindowAndPaperScale() throws {
        let frame = CGRect(x: -400, y: 0, width: 1600, height: 1700)
        var interaction = ChapterMapInteraction(bounds: frame, size: .init(width: 450, height: 500))
        interaction.focus(on: .init(x: 150, y: 750), scale: 1.2)
        let point = interaction.viewport.outputCenter
        interaction.update(bounds: frame, size: .init(width: 330, height: 400))
        XCTAssertEqual(interaction.viewport.outputCenter, point)
        XCTAssertEqual(interaction.viewport.scale, 1.2, accuracy: 0.001)
        let paper = OutputLayout.paperScale(width: 465)
        XCTAssertEqual(147 * paper / OutputLayout.paperScale(width: 465), 147, accuracy: 0.001)
        XCTAssertEqual(2 * paper, OutputLayout.paperScale(width: 930), accuracy: 0.001)
    }
}

extension OutputGuideTests {
    func testOnlyCollectedInkAndItsOwnTitleCanSupplyTheHandwrittenClue() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha."])
        let page = PageKey(bookID: book.id, index: 0)
        let rect = CGRect(x: 2, y: 2, width: 20, height: 20)
        let copy = InkAttachment(page: page, region: rect, geometry: .init(canvasToPage: .identity,
            crop: rect, rotation: 0), drawingData: Data([1]), recognizedText: "隐藏识别")
        var cards = ChapterCards()
        let id = UUID()
        cards.insert(.init(id: id, source: .ink(page, rect), note: "隐藏备注", inkCopies: [copy]))
        let unnamed = try XCTUnwrap(makeGuide(book, cards: cards).cardClue(id))
        XCTAssertEqual(unnamed.source, .handwriting)
        XCTAssertEqual(unnamed.text, "我的手绘")
        XCTAssertTrue(unnamed.spoken.contains("已收录"))
        XCTAssertFalse(unnamed.spoken.contains("隐藏"))
        cards.update(id) { $0.customTitle = "检查思路" }
        let named = try XCTUnwrap(makeGuide(book, cards: cards).cardClue(id))
        XCTAssertEqual(named.source, .handwritingTitle)
        XCTAssertEqual(named.text, "检查思路")
        XCTAssertTrue(named.spoken.contains("我的标题"))
        XCTAssertFalse(named.spoken.contains("隐藏"))
    }
}
