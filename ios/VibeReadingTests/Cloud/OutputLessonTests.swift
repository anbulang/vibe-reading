import PencilKit
import XCTest
@testable import VibeReading

final class OutputLessonTests: XCTestCase {
    private let scope = OutputScope(bookID: "window", entryID: UUID(), pages: 5..<9)

    private func stroke(_ y: Int) -> PKStroke {
        let points = [0, 20, 42].map { x in
            PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(x) / 100,
                          size: CGSize(width: 4, height: 4), opacity: 1, force: 0.7, azimuth: 0, altitude: 1)
        }
        return PKStroke(ink: PKInk(.pen, color: .blue),
                        path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: Double(y))),
                        randomSeed: UInt32(y))
    }

    func testBrowsingAndEmptyRetellDoNotCreateDraft() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.view.mode = .free
        editor.reference(.init(cardID: UUID(), version: "v1"), at: 10)
        editor.type("  \n", at: 20)
        XCTAssertNil(editor.archive.draft)
        XCTAssertNil(editor.finish(at: 25))
        editor.type("步长为 2", at: 100)
        let first = try XCTUnwrap(editor.finish(at: 110))
        XCTAssertEqual(first.hints.count, 1)
        XCTAssertEqual(first.view.mode, .free)
        editor.begin(.retell)
        XCTAssertTrue(editor.board.text.isEmpty)
        XCTAssertNil(editor.archive.draft)
        XCTAssertNil(editor.finish(at: 140))
        XCTAssertEqual(OutputEditor(archive: editor.archive).reviewing, first)
    }

    func testSupplementPreservesPredecessorAndRetellStartsBlank() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.type("长度 4", at: 100)
        editor.view.mode = .free
        editor.view.paperY = 240
        let first = try XCTUnwrap(editor.finish(at: 150))
        editor.begin(.supplement)
        XCTAssertEqual(editor.board.text, "长度 4")
        XCTAssertEqual(editor.view.paperY, 240)
        editor.type("长度 4，步长 2", at: 200)
        editor.type("长度 4", at: 300)
        XCTAssertNil(editor.archive.draft)
        editor.type("长度 4，重叠 2", at: 350)
        let second = try XCTUnwrap(editor.finish(at: 400))
        XCTAssertEqual(second.parentID, first.id)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(editor.archive.completed.first, first)
        XCTAssertEqual(editor.archive.board(for: second, at: 349).text, "长度 4")
        editor.begin(.retell)
        editor.type("两个窗口", at: 1)
        XCTAssertNil(editor.archive.draft?.parentID)
        editor.discard()
        XCTAssertEqual(editor.reviewing, second)
        XCTAssertNil(editor.archive.draft)
    }

    func testRestoresOnlyRealDraftWithoutPromotingViewportChanges() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.type("画一画", at: 11)
        let editTime = try XCTUnwrap(editor.archive.draft?.updatedAt)
        editor.view.mode = .free
        editor.view.paperY = 510
        editor.view.ratio = 0.38
        editor.view.input = .text
        let data = try PropertyListEncoder().encode(editor.archive)
        let again = OutputEditor(archive: try PropertyListDecoder().decode(OutputArchive.self, from: data))
        XCTAssertEqual(again.view, editor.view)
        XCTAssertEqual(again.board.text, "画一画")
        XCTAssertEqual(again.archive.draft?.updatedAt, editTime)
        XCTAssertNil(again.reviewing)
        XCTAssertEqual(again.archive.draft?.steps.count, 1)
    }

    func testInkAndErasureReplayOnlyAtTheirTime() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        let a = stroke(19), b = stroke(77)
        editor.draw(PKDrawing(strokes: [a]), at: 500)
        editor.draw(PKDrawing(strokes: [a, b]), at: 1100)
        editor.draw(PKDrawing(strokes: [b]), at: 1300)
        let take = try XCTUnwrap(editor.finish(at: 1500))
        let archive = editor.archive
        XCTAssertEqual(archive.ink.count, 2)
        XCTAssertEqual(archive.board(for: take, at: 0).ink.count, 0)
        XCTAssertEqual(archive.board(for: take, at: 501).ink.count, 1)
        XCTAssertEqual(archive.board(for: take, at: 1200).ink.count, 2)
        let after = try archive.drawing(for: archive.board(for: take, at: 1350))
        XCTAssertEqual(after.strokes.count, 1)
        XCTAssertEqual(after.strokes.first?.path.first?.location.y, 77)
        XCTAssertEqual(after.strokes.first?.randomSeed, 77)
        XCTAssertEqual(archive.board(for: take, at: 1600), take.board)
    }

    func testClearingOnlyInkAndUndoingASupplementDoesNotKeepAnEmptyTake() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        let one = PKDrawing(strokes: [stroke(17)])
        editor.draw(one, at: 50)
        editor.draw(PKDrawing(), at: 60)
        XCTAssertNil(editor.archive.draft)
        editor.draw(one, at: 70)
        let first = try XCTUnwrap(editor.finish(at: 75))
        editor.begin(.supplement)
        editor.draw(PKDrawing(), at: 10)
        editor.draw(one, at: 20)
        XCTAssertNil(editor.archive.draft)
        XCTAssertEqual(editor.archive.completed, [first])
    }

    func testReopenedSupplementReusesInkAndDetectsChangedStrokeWithSameStamp() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.draw(PKDrawing(strokes: [stroke(42)]), at: 80)
        let first = try XCTUnwrap(editor.finish(at: 90))
        editor = OutputEditor(archive: editor.archive)
        editor.begin(.supplement)
        let original = try editor.archive.drawing(for: first.board)
        var moved = original.strokes[0]
        moved.transform = CGAffineTransform(translationX: 3, y: 0)
        editor.draw(PKDrawing(strokes: [moved]), at: 10)
        XCTAssertNotNil(editor.archive.draft)
        editor.draw(original, at: 20)
        XCTAssertNil(editor.archive.draft)
        editor.draw(PKDrawing(), at: 25)
        XCTAssertNil(editor.finish(at: 30))
        XCTAssertEqual(editor.archive.completed, [first])
    }

    func testOnlyAudioIsRealExpressionAndReopeningDoesNotRecord() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        let clip = OutputClip(kind: .audio, start: 700, duration: 910)
        editor.append(clip)
        let restored = OutputEditor(archive: editor.archive)
        XCTAssertEqual(restored.archive.draft?.clips, [clip])
        XCTAssertEqual(restored.elapsed, 1610)
        let first = try XCTUnwrap(editor.finish(at: 1100))
        XCTAssertEqual(first.duration, 1610)
        editor.begin(.supplement)
        XCTAssertTrue(editor.archive.draft == nil)
        XCTAssertEqual(editor.elapsed, 0)
    }
}
