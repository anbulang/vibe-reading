import XCTest
@testable import VibeReading

final class OutputDraftTests: OutputFixture {
    func testSecondEditDuringSaveIsNotMarkedSavedByFirstWrite() async throws {
        let library = BookLibrary(root: root)
        let (_, scope) = try await prepare(library)
        var held: CheckedContinuation<Void, Never>?
        var writes = 0
        let draft = OutputDraft(archive: .init(scope: scope)) { value in
            writes += 1
            if writes == 1 { await withCheckedContinuation { held = $0 } }
            return try await library.saveOutput(value)
        }
        draft.edit { $0.type("第一句", at: 100) }
        let saving = Task { await draft.flush() }
        while held == nil { await Task.yield() }
        draft.edit { $0.type("第一句和第二句", at: 150) }
        XCTAssertEqual(draft.status, .pending)
        held?.resume()
        let success = await saving.value
        XCTAssertTrue(success)
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(draft.status, .saved)
        let cold = try await library.loadOutput(scope)
        XCTAssertEqual(cold.draft?.board.text, "第一句和第二句")
        XCTAssertEqual(cold.revision, draft.archive.revision)
    }

    func testFailedFinishOrDiscardKeepsEditsUntilRetried() async throws {
        let library = BookLibrary(root: root)
        let (_, scope) = try await prepare(library)
        final class Gate { var reject = false }
        let gate = Gate()
        let draft = OutputDraft(archive: .init(scope: scope)) { value in
            if gate.reject { throw CocoaError(.fileWriteOutOfSpace) }
            return try await library.saveOutput(value)
        }
        draft.edit { $0.type("我的例子", at: 150) }
        _ = await draft.flush()
        gate.reject = true
        let failed = await draft.finish(at: 180)
        XCTAssertFalse(failed)
        XCTAssertNil(draft.reviewing)
        XCTAssertEqual(draft.status, .failed)
        XCTAssertEqual(draft.archive.draft?.board.text, "我的例子")
        gate.reject = false
        let done = await draft.finish(at: 200)
        XCTAssertTrue(done)
        let parent = try XCTUnwrap(draft.reviewing)
        draft.begin(.supplement)
        draft.edit { $0.type("我的补充", at: 60) }
        _ = await draft.flush()
        gate.reject = true
        let discarded = await draft.discard()
        XCTAssertFalse(discarded)
        XCTAssertEqual(draft.archive.draft?.parentID, parent.id)
        gate.reject = false
        _ = await draft.discard()
        XCTAssertEqual(draft.reviewing, parent)
        let saved = try await library.loadOutput(scope)
        XCTAssertNil(saved.draft)
        XCTAssertEqual(saved.completed, [parent])
        let home = try await library.outputHome()
        XCTAssertNil(home.continuation, "没有草稿时首页隐藏接着上次")
    }

    func testSupplementPlaybackKeepsItsParentAndIndependentRetellSeparate() throws {
        var editor = OutputEditor(archive: .init(scope: .init(bookID: "A", entryID: nil, pages: 0..<4)))
        let clip = OutputClip(kind: .audio, start: 300, duration: 400)
        editor.append(clip)
        editor.type("长度", at: 500)
        let a = try XCTUnwrap(editor.finish(at: 800))
        editor.begin(.supplement)
        editor.type("长度和间隔", at: 140)
        let b = try XCTUnwrap(editor.finish(at: 150))
        editor.begin(.retell)
        editor.type("新讲法", at: 100)
        let c = try XCTUnwrap(editor.finish(at: 220))
        let saved = editor.archive
        XCTAssertEqual(saved.lineage(of: b), [a, b])
        XCTAssertEqual(saved.lineage(of: c), [c])
        XCTAssertEqual(saved.board(for: a, at: clip.start + 199).text, "")
        XCTAssertEqual(saved.board(for: a, at: clip.start + 200).text, "长度")
        XCTAssertEqual(saved.board(for: b, at: 139).text, "长度")
        XCTAssertEqual(saved.board(for: c, at: 0).text, "")
    }
}
