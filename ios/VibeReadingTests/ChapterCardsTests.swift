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
