import PencilKit
import XCTest
@testable import VibeReading

@MainActor
final class OutputJourneyTests: CloudPDFTestCase {
    func testDamagedParentInkDoesNotOpenAnEmptySupplement() throws {
        let scope = OutputScope(bookID: "owned", entryID: nil, pages: 0..<3)
        let id = UUID()
        var parent = OutputTake()
        parent.board.ink = [id]
        parent.finishedAt = .now
        let value = OutputArchive(scope: scope, completed: [parent], ink: [id: Data([1])])
        let lesson = OutputDraft(archive: value) { $0 }
        lesson.begin(.supplement)
        XCTAssertEqual(lesson.reviewing, parent)
        XCTAssertNil(lesson.archive.draft)
        XCTAssertEqual(lesson.archive.completed, [parent])
    }

    func testTimelineStartsAtExpressionAndOmitsTimeAway() {
        var clock = OutputClock(elapsed: 0)
        XCTAssertEqual(clock.read(at: 250), 0)
        XCTAssertEqual(clock.start(at: 340), 0)
        XCTAssertEqual(clock.start(at: 342), 2000)
        XCTAssertEqual(clock.read(at: 343), 3000)
        clock = OutputClock(elapsed: 3200)
        XCTAssertEqual(clock.read(at: 86000), 3200)
        XCTAssertEqual(clock.start(at: 86200), 3200)
        XCTAssertEqual(clock.read(at: 86201), 4200)
    }

    func testChapterDraftReopenSupplementAndRetell() async throws {
        let root = folder.appending(path: "练习书库")
        let library = BookLibrary(root: root)
        let store = ReaderStore(root: root)
        let file = try makeBook(lines: ["2.1 A window\nFour tokens.", "2.2 A stride\nTwo tokens."])
        let book = try await library.importPDF(from: file.url)
        let chapter = try XCTUnwrap(book.chapters.first)
        let anchor = try text("Four tokens", in: book)
        var record = ReaderRecord()
        record.revision = 1
        let card = record.cards.upsert(anchor, action: .mark(.yellow))
        record.cards.update(card) { $0.note = "窗口" }
        record.position = .init(pageIndex: 1, pagePoint: CGPoint(x: 45, y: 300), fitRatio: 1)
        _ = try await store.saveRecord(record, for: book.id)
        let input = OrganizationInput(book: book, chapter: chapter, cards: record.cards, supplements: false)
        let before = try await input.versioned()
        let outline = try ChapterOutline.read(book: book, chapter: chapter)
        let materials = ChapterMaterials.make(outline: outline, cards: record.cards)
        var original = try await library.organizationArchive(for: book.id)
        _ = original.begin(materials, version: before.1, for: book, automatic: false, send: false)
        try await library.saveOrganization(original, for: book)
        let review = OrganizationReview(book: book, archive: original, pages: chapter.pages)
        let scope = OutputScope(review)
        let guide = OutputGuide(snapshot: .init(review: review, cards: record.cards, sections: materials.sections,
                                               active: true, recordUnavailable: false,
                                               outdated: false, suggestionsCurrent: true))
        let draft = OutputDraft(archive: try await library.loadOutput(scope)) { try await library.saveOutput($0) }
        let hint = guide.hint(card)
        draft.edit { $0.reference(hint, at: 0) }
        _ = await draft.flush()
        let browsing = try await library.loadOutput(scope)
        XCTAssertNil(browsing.revision)
        let points = [8, 23, 40].map { x in
            PKStrokePoint(location: .init(x: x, y: 14), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 0.65, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .blue),
                              path: PKStrokePath(controlPoints: points, creationDate: .now))
        draft.edit {
            $0.draw(PKDrawing(strokes: [stroke]), at: 200)
            $0.view.mode = .free
            $0.view.paperY = 220
            $0.view.textY = 57
            $0.view.cardID = card
            $0.view.mapCenter = CGPoint(x: 10, y: 87)
            $0.view.mapScale = 1.3
        }
        _ = await draft.flush()
        let cold = BookLibrary(root: root)
        let loaded = try await cold.loadOutput(scope)
        let reopened = OutputDraft(archive: loaded) { try await cold.saveOutput($0) }
        XCTAssertEqual(reopened.editor.view, draft.editor.view)
        XCTAssertEqual(try loaded.drawing(for: reopened.editor.board).strokes.count, 1)
        XCTAssertEqual(reopened.editor.current.hints, [hint])
        reopened.edit { $0.type("画四个格子", at: 310) }
        _ = await reopened.finish(at: 600)
        let first = try XCTUnwrap(reopened.reviewing)
        reopened.begin(.supplement)
        reopened.edit { $0.type("画四个格子，再向右挪两格", at: 1) }
        _ = await reopened.finish(at: 3)
        let second = try XCTUnwrap(reopened.reviewing)
        XCTAssertEqual(second.parentID, first.id)
        XCTAssertEqual(second.board.ink, first.board.ink)
        reopened.begin(.retell)
        _ = await reopened.flush()
        let after = try await cold.loadOutput(scope)
        XCTAssertNil(after.draft)
        XCTAssertEqual(after.completed, [first, second])
        XCTAssertEqual(after.ink.count, 1)
        let home = try await cold.outputHome()
        XCTAssertEqual(home.single, scope.route)
        let persisted = try await ReaderStore(root: root).loadRecord(book.id)
        XCTAssertEqual(persisted?.cards.items, record.cards.items)
        XCTAssertEqual(persisted?.position, record.position)
        let check = try await cold.organizationArchive(for: book.id)
        XCTAssertEqual(check, original)
        let nextInput = OrganizationInput(book: book, chapter: chapter, cards: try XCTUnwrap(persisted?.cards),
                                          supplements: false)
        let version = try await nextInput.versioned()
        XCTAssertEqual(version.0, before.0)
        XCTAssertEqual(version.1, before.1)
    }
}
