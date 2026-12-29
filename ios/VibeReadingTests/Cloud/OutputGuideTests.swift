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

    func testCompletedGuideSupersedesTheSceneBuiltWhileMaterialsWereRefreshing() throws {
        let book = try makeBook(lines: ["2.1 One\nAlpha beta."])
        var cards = ChapterCards()
        let removed = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let first = try makeGuide(book, cards: cards)
        let oldRequest = first.sceneRequest(temporary: [:])
        let firstScene = ChapterMapScene(map: first.map, temporary: oldRequest.temporary)
        let oldRect = try XCTUnwrap(firstScene.layout.frames[.card(removed)])
        let center = CGPoint(x: oldRect.midX, y: oldRect.midY)
        XCTAssertEqual(firstScene.hit(center), .select(.node(.card(removed))))

        // 材料已换版，讲解投影稍后才交付，期间画布可能按旧投影先排好一次。
        cards.remove(removed)
        let added = try cards.upsert(text("beta", in: book), action: .mark(.green))
        let current = try makeGuide(book, cards: cards)
        let request = current.sceneRequest(temporary: [:])
        XCTAssertNotEqual(oldRequest, request)
        XCTAssertEqual(request, current.sceneRequest(temporary: [:]))
        let scene = request == oldRequest ? firstScene : ChapterMapScene(map: current.map, temporary: request.temporary)
        XCTAssertNil(scene.layout.frames[.card(removed)])
        XCTAssertEqual(scene.hit(center), .select(.node(.card(added))))
        let section = ChapterMap.Node.section(try XCTUnwrap(current.map.sections.first).key)
        let folded = current.sceneRequest(temporary: [section: false])
        XCTAssertNotEqual(request, folded)
        XCTAssertNil(ChapterMapScene(map: current.map, temporary: folded.temporary).layout.frames[.card(added)])
    }
}
