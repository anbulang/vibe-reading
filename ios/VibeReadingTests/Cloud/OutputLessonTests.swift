import PencilKit
import XCTest
@testable import VibeReading

final class OutputLessonTests: XCTestCase {
    private let scope = OutputScope(bookID: "window", entryID: UUID(), pages: 5..<9)

    func testOverlappingRangeReturnsToOneEditorForSameBookEntry() {
        let a = scope.route
        let b = OrganizationRoute(bookID: a.bookID, pages: 5..<7, entryID: a.entryID)
        let other = OrganizationRoute(bookID: a.bookID, pages: a.pages, entryID: UUID())
        var path: [ReaderDestination] = [.reading, .output(a)]
        path.showOutput(b)
        XCTAssertEqual(path, [.reading, .output(a), .output(b)])
        path.showOutput(a)
        XCTAssertEqual(path, [.reading, .output(a)])
        path.showOutput(other)
        XCTAssertEqual(path, [.reading, .output(a), .output(other)])
        var fromShelf: [ReaderDestination] = [.output(nil)]
        fromShelf.showOutput(a)
        fromShelf.showOutput(b)
        fromShelf.showOutput(a)
        XCTAssertEqual(fromShelf, [.output(nil), .output(a)])
        // 刚打开书时章节整理在异步恢复，阅读页第一次进入可能还没有书目实例号。
        let loading = OrganizationRoute(bookID: a.bookID, pages: a.pages, entryID: nil)
        var early: [ReaderDestination] = [.reading, .output(loading), .output(b)]
        early.showOutput(a)
        XCTAssertEqual(early, [.reading, .output(loading)])
        let different = OrganizationRoute(bookID: "other", pages: a.pages, entryID: a.entryID)
        early.showOutput(different)
        XCTAssertEqual(early.last, .output(different))
    }

    func testTwoDelayedStrokesWaitForBothAndIgnoreCancelledOrEmptyEraser() {
        var ink = OutputInkDelivery()
        ink.begin(eraser: false)
        ink.end()
        ink.begin(eraser: false)
        ink.capture(added: 1)
        ink.end()
        for _ in 0..<25 { ink.capture(added: 0) }
        XCTAssertFalse(ink.ready, "一笔迟到不能替另一笔签收，等待超时也不能完成")
        ink.capture(added: 1)
        XCTAssertTrue(ink.ready)
        ink.begin(eraser: false)
        ink.end()
        ink.begin(eraser: false)
        ink.cancel()
        XCTAssertFalse(ink.ready, "取消本笔不能清除上一笔")
        ink.capture(added: 1)
        XCTAssertTrue(ink.ready)
        ink.begin(eraser: true)
        XCTAssertFalse(ink.ready)
        ink.end()
        XCTAssertTrue(ink.ready, "空擦没有新笔画")
        ink.begin(eraser: false)
        ink.end()
        ink.begin(eraser: false)
        ink.capture(added: 2)
        XCTAssertFalse(ink.ready, "笔仍未离开")
        ink.end()
        XCTAssertTrue(ink.ready, "一份快照也可以交回两笔")
    }


    func testSupplementIgnoresWhitespaceOnInheritedInkButRetainsRealFormatting() throws {
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.draw(PKDrawing(strokes: [stroke(20)]), at: 0)
        let original = try XCTUnwrap(editor.finish(at: 10))
        editor.begin(.supplement)
        editor.type("  \n", at: 1)
        XCTAssertNil(editor.archive.draft?.id)
        XCTAssertFalse(editor.hasExpression)
        guard !editor.hasExpression else { return }
        XCTAssertNil(editor.finish(at: 2))
        editor.type("  例子\n", at: 3)
        let addition = try XCTUnwrap(editor.finish(at: 4))
        XCTAssertEqual(addition.parentID, original.id)
        XCTAssertEqual(addition.board.text, "  例子\n")
        editor.begin(.supplement)
        editor.type("例子   ", at: 1)
        XCTAssertFalse(editor.hasExpression)
        editor.append(.init(kind: .audio, start: 3, duration: 120))
        XCTAssertTrue(editor.hasExpression)
    }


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
