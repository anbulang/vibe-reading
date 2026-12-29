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

    func testLeavingForHistoryPausesOnlyAfterSuccessfulSave() async {
        let scope = OutputScope(bookID: "owned", entryID: nil, pages: 0..<3)
        let draft = OutputDraft(archive: .init(scope: scope)) { value in
            if value.draft?.board.text == "尚未保存" { throw CocoaError(.fileWriteOutOfSpace) }
            return value
        }
        let session = OutputSessionLifecycle(draft: draft)
        func type(_ text: String, at uptime: TimeInterval) {
            let time = session.startTimeline(at: uptime)
            draft.edit { $0.type(text, at: time) }
        }
        type("开头", at: 10)
        _ = await draft.flush()
        XCTAssertEqual(session.time(at: 11), 1000, "普通自动保存不中断讲解")
        type("尚未保存", at: 12)
        let failed = await session.leave()
        XCTAssertFalse(failed)
        XCTAssertEqual(session.time(at: 13), 3000, "保存失败时留在编辑器")
        type("再试一次", at: 14)
        let saved = await session.leave()
        XCTAssertTrue(saved)
        XCTAssertEqual(session.time(at: 300), 4000)
        type("回看后继续", at: 400)
        XCTAssertEqual(draft.archive.draft?.steps.last?.time, 4000)
        XCTAssertEqual(session.time(at: 401), 5000)
    }

    func testForegroundDuringSlowRetryStillClosesNextRecordingOnBackground() async throws {
        let scope = OutputScope(bookID: "owned", entryID: nil, pages: 0..<3)
        var held: CheckedContinuation<Void, Never>?
        var writes = 0
        let draft = OutputDraft(archive: .init(scope: scope)) { value in
            writes += 1
            if writes == 1 { throw CocoaError(.fileWriteOutOfSpace) }
            if writes == 2 { await withCheckedContinuation { held = $0 } }
            return value
        }
        let session = OutputSessionLifecycle(draft: draft)
        let time = session.startTimeline(at: 10)
        draft.edit { $0.type("原稿", at: time) }
        let saved = await draft.flush()
        XCTAssertFalse(saved)
        let retry = Task { await session.perform { await draft.retry() } }
        while held == nil { await Task.yield() }
        var stopped = false
        let first = try XCTUnwrap(session.background(at: 11) { _ in stopped = true })
        while !stopped { await Task.yield() }
        session.resume()
        XCTAssertTrue(session.busy)
        held?.resume()
        _ = await retry.value
        await first.value
        XCTAssertFalse(session.busy)
        XCTAssertEqual(session.startTimeline(at: 300), 0)

        var recording = OutputRecording()
        let id = try XCTUnwrap(recording.request(.audio))
        XCTAssertTrue(recording.started(id, microphone: true, at: session.startTimeline(at: 301)))
        let next = try XCTUnwrap(session.background(at: 302) { _ in
            _ = recording.stop(pause: false, at: session.time(at: 302))
            if let clip = recording.closed(id, duration: 1300, hasAudio: true, interrupted: true) {
                draft.edit { $0.append(clip) }
            }
            await draft.flush()
        })
        await next.value
        XCTAssertTrue(recording.idle)
        XCTAssertTrue(session.busy, "仍在后台时不能恢复输入")
        session.resume()
        XCTAssertFalse(session.busy)
        XCTAssertTrue(recording.idle)
        XCTAssertEqual(session.startTimeline(at: 600), 2300, "从片段实际结束处继续")
    }

    func testForegroundBeforeBackgroundTaskStartsKeepsLastInputAtInterruption() async throws {
        let scope = OutputScope(bookID: "owned", entryID: nil, pages: 0..<3)
        let draft = OutputDraft(archive: .init(scope: scope)) { $0 }
        let session = OutputSessionLifecycle(draft: draft)
        let start = session.startTimeline(at: 10)
        draft.edit { $0.type("开头", at: start) }
        let closing = try XCTUnwrap(session.background(at: 13) { _ in
            let time = session.startTimeline(at: 50)
            draft.edit { $0.type("最后输入", at: time) }
            await draft.flush()
        })
        session.resume()
        XCTAssertTrue(session.busy, "收尾任务尚未启动时也要等待它完成")
        await closing.value
        XCTAssertFalse(session.busy)
        XCTAssertEqual(draft.archive.draft?.steps.last?.time, 3000)
        XCTAssertEqual(session.startTimeline(at: 100), 3000)
    }

    func testGoingBackToBackgroundBeforeClosingFinishesCancelsReturn() async throws {
        let scope = OutputScope(bookID: "owned", entryID: nil, pages: 0..<3)
        let draft = OutputDraft(archive: .init(scope: scope)) { $0 }
        let session = OutputSessionLifecycle(draft: draft)
        var held: CheckedContinuation<Void, Never>?
        let closing = try XCTUnwrap(session.background { _ in
            await withCheckedContinuation { held = $0 }
            await draft.flush()
        })
        while held == nil { await Task.yield() }
        session.resume()
        _ = session.background { _ in await draft.flush() }
        held?.resume()
        await closing.value
        XCTAssertTrue(session.busy, "第二次切后台后，不能消费前一次回前台的请求")
        session.resume()
        XCTAssertFalse(session.busy)
        XCTAssertNil(draft.archive.draft)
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
