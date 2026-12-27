import XCTest
@testable import VibeReading

final class OutputDraftTests: OutputFixture {
    func testDiscardOfUnsavedClipRemovesOnlyThisTakeAfterSuccess() async throws {
        let library = BookLibrary(root: root)
        let (_, scope) = try await prepare(library)
        var editor = OutputEditor(archive: .init(scope: scope))
        let old = OutputClip(kind: .audio, start: 0, duration: 190)
        let original = try await library.outputMediaURL(for: scope, clip: old, creating: true)
        try Data([1]).write(to: original)
        editor.append(old)
        _ = editor.finish(at: 190)
        let saved = try await library.saveOutput(editor.archive)
        let draft = OutputDraft(archive: saved, library: library)
        XCTAssertTrue(draft.begin(.supplement))
        let addition = OutputClip(kind: .screen, start: 0, duration: 110)
        let extra = try await library.outputMediaURL(for: scope, clip: addition, creating: true)
        try Data([2]).write(to: extra)
        draft.edit { $0.append(addition) }
        let discarded = await draft.discard()
        XCTAssertTrue(discarded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extra.path))
        let restored = try await library.loadOutput(scope)
        XCTAssertEqual(restored, saved)
    }

    func testDiscardWaitsForInFlightWriteAndDoesNotResaveNextEdit() async throws {
        let library = BookLibrary(root: root)
        let (_, scope) = try await prepare(library)
        var held: CheckedContinuation<Void, Never>?
        var written: [String] = []
        let draft = OutputDraft(archive: .init(scope: scope)) { value in
            written.append(value.draft?.board.text ?? "已清空")
            if written.count == 1 { await withCheckedContinuation { held = $0 } }
            return try await library.saveOutput(value)
        }
        draft.edit { $0.type("已提交", at: 0) }
        let save = Task { await draft.flush() }
        while held == nil { await Task.yield() }
        draft.edit { $0.type("即将撤回", at: 1) }
        let discard = Task { await draft.discard() }
        while !draft.finalizing { await Task.yield() }
        held?.resume()
        _ = await save.value
        let success = await discard.value
        XCTAssertTrue(success)
        let restored = try await library.loadOutput(scope)
        XCTAssertNil(restored.draft)
        XCTAssertEqual(written, ["已提交", "已清空"])
    }

    func testClearedLegacyDraftCanContinueOnlyInSameTake() async throws {
        let library = BookLibrary(root: root)
        let (book, scope) = try await prepare(library)
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.type("拆章之前", at: 0)
        let initial = try await library.saveOutput(editor.archive)
        var chapters = ChapterDraft(book: book)
        try chapters.apply(.split(title: "下半段", firstPage: 3), at: 0)
        _ = try await library.saveChapters(chapters, for: book)
        let draft = OutputDraft(archive: initial) { try await library.saveOutput($0) }
        draft.edit { $0.type("", at: 10) }
        let cleared = await draft.flush()
        XCTAssertTrue(cleared)
        let blank = try await library.loadOutput(scope)
        XCTAssertNil(blank.draft)
        var unrelated = OutputEditor(archive: blank)
        unrelated.type("另一个旧章新稿", at: 0)
        try await expectStale(unrelated.archive, library)
        draft.edit { $0.type("继续原稿", at: 50) }
        let saved = await draft.flush()
        XCTAssertTrue(saved)
        let restored = try await library.loadOutput(scope)
        XCTAssertEqual(restored.draft?.id, initial.draft?.id)
        XCTAssertEqual(restored.draft?.board.text, "继续原稿")
        let finished = await draft.finish(at: 52)
        XCTAssertTrue(finished)
        XCTAssertEqual(draft.reviewing?.id, initial.draft?.id)
    }

    func testDiscardSkipsUnsavablePendingChange() async throws {
        let library = BookLibrary(root: root)
        let (_, scope) = try await prepare(library)
        let draft = OutputDraft(archive: .init(scope: scope)) { value in
            if value.draft?.board.text == "尚未能落盘" { throw CocoaError(.fileWriteOutOfSpace) }
            return try await library.saveOutput(value)
        }
        draft.edit { $0.type("先保存", at: 0) }
        _ = await draft.flush()
        draft.edit { $0.type("尚未能落盘", at: 15) }
        let failed = await draft.flush()
        XCTAssertFalse(failed)
        let discarded = await draft.discard()
        XCTAssertTrue(discarded)
        let again = await draft.flush()
        XCTAssertTrue(again)
        XCTAssertEqual(draft.status, .empty)
        let disk = try await library.loadOutput(scope)
        XCTAssertNil(disk.draft)
        XCTAssertTrue(disk.completed.isEmpty)
    }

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
        let done = await draft.retry()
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
        _ = await draft.retry()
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
