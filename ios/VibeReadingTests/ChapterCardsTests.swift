import XCTest
@testable import VibeReading

enum CardSample {
    static func anchor(at offset: Int = 10, page: Int = 2, text: String = "stride", book: String = "book") -> TextAnchor {
        TextAnchor(page: .init(bookID: book,index:page),
                   ranges: [NSRange(location:offset,length:text.utf16.count)],
                   rects: [CGRect(x:72,y:450,width:90,height:20)], quote:text,needsReview:false)
    }
}

final class ChapterCardsTests: XCTestCase {
    func testSameRangeReusesCardAndSameTextElsewhereDoesNot() throws {
        var cards = ChapterCards()
        let first = CardSample.anchor()
        let second = CardSample.anchor(at:55)
        let id = cards.upsert(first, action:.mark(.yellow))
        XCTAssertEqual(cards.upsert(first,action:.explain), id)
        XCTAssertNotEqual(cards.upsert(second,action:.mark(.yellow)), id)
        XCTAssertEqual(cards.items.count,2)
        var reopened = try JSONDecoder().decode(ChapterCards.self,from:JSONEncoder().encode(cards))
        XCTAssertEqual(reopened.upsert(first,action:.mark(.green)), id)
        XCTAssertEqual(reopened.items.first?.highlight,.green)
    }

    func testExplainBeforeMark() {
        var cards = ChapterCards()
        let anchor = CardSample.anchor()
        let id = cards.upsert(anchor,action:.explain)
        XCTAssertEqual(cards.items.count,1)
        XCTAssertNil(cards.items.first?.highlight)
        XCTAssertEqual(cards.upsert(anchor,action:.mark(.pink)),id)
        XCTAssertEqual(cards.items.first?.highlight,.pink)
    }

    func testAdjustingFreshMarkMovesOneCardAndRespectsExistingDestination() {
        var cards = ChapterCards()
        let old = CardSample.anchor(at: 2)
        let existing = cards.upsert(old, action: .mark(.pink))
        let fresh = cards.upsert(CardSample.anchor(at: 25), action: .mark(.green))
        let expanded = CardSample.anchor(at: 25, text: "stride is two")
        XCTAssertEqual(cards.upsert(expanded, action: .mark(.green), refining: fresh), fresh)
        XCTAssertEqual(cards[fresh]?.source.text, expanded)
        XCTAssertEqual(cards.items.count, 2)
        XCTAssertEqual(cards.upsert(old, action: .mark(.green), refining: fresh), existing)
        XCTAssertEqual(cards.items.map(\.id), [existing])
        XCTAssertEqual(cards[existing]?.highlight, .pink)
        XCTAssertTrue(cards.valid)
    }

    func testUnmarkKeepsConversationsAndInkAndRemovesOnlyPlainHighlights() throws {
        var cards = ChapterCards()
        let a = CardSample.anchor(at: 2)
        let chat = cards.upsert(a, action: .mark(.blue))
        cards.update(chat) { $0.conversation.draft = "这段再看看" }
        let ink = cards.upsert(CardSample.anchor(at: 25), action: .mark(.pink))
        let attachment = try LassoSample.attachment(book: "book")
        cards.update(ink) { $0.attachments = [attachment] }
        let plain = cards.upsert(CardSample.anchor(at: 45), action: .mark(.yellow), refining: chat)
        XCTAssertEqual(cards[chat]?.source.text, a)
        for id in [plain, chat, ink] { cards.removeHighlight(id) }
        XCTAssertEqual(cards.items.map(\.id), [chat, ink])
        XCTAssertTrue(cards.items.allSatisfy { $0.highlight == nil })
        XCTAssertEqual(cards[chat]?.conversation.draft, "这段再看看")
        XCTAssertEqual(cards[ink]?.attachments, [attachment])
        XCTAssertEqual(cards.upsert(a, action: .mark(.yellow)), chat)
        XCTAssertTrue(cards.valid)
    }

    func testNoExplanationForDraftPlaceholderOrEmptyReply() {
        var card = ReadingCard(id: UUID(), source: .text(CardSample.anchor()), highlight: .yellow)
        card.conversation.draft = "还没发出"
        card.conversation.messages.append(.init(role: .reader, text: "为什么？"))
        for text in ["此选段暂无模拟解释", "这个问题暂无模拟解答", " \n"] {
            card.conversation.messages.append(.init(role: .assistant, text: text))
        }
        XCTAssertFalse(card.hasExplanation)
        XCTAssertEqual(card.displayHighlight, .yellow)
        card.conversation.messages.append(.init(role: .assistant, text: "先看第一组输入。"))
        card.conversation.failed = true
        XCTAssertTrue(card.hasExplanation)
        XCTAssertEqual(card.displayHighlight, .aurora)
    }

    func testOverlapStaysDistinct() {
        var cards = ChapterCards()
        let first = cards.upsert(CardSample.anchor(at:13),action:.mark(.yellow))
        let earlier = cards.upsert(CardSample.anchor(at:10),action:.mark(.yellow))
        XCTAssertNotEqual(first, earlier)
        XCTAssertEqual(cards.items.map(\.id),[earlier,first])
    }

    func testRejectsBadTextGeometryWhenRestoringRecord() throws {
        var record = ReaderRecord()
        var text = CardSample.anchor()
        text.rects = []
        _ = record.cards.upsert(text, action: .mark(.yellow))
        XCTAssertFalse(record.isValid)
    }

    func testOldRecordHasEmptyCollection() throws {
        let bytes = Data(#"{"version":1,"revision":4,"mode":"write","color":"red","inkTool":"pen","showsSidebar":false}"#.utf8)
        let saved = try JSONDecoder().decode(ReaderRecord.self,from:bytes)
        XCTAssertEqual(saved.cards.items.count,0)
        XCTAssertEqual(saved.color,.red)
    }
}
