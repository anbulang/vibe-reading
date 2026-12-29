import XCTest
@testable import VibeReading

final class OutputRecordingTests: XCTestCase {
    func testScreenAndMicrophonePurposesCoverOnlyLocalRecording() throws {
        #if os(macOS)
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: ios.appendingPathComponent("VibeReading/Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #else
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        #endif
        let screen = try XCTUnwrap(info["NSScreenCaptureUsageDescription"] as? String)
        XCTAssertTrue(screen.contains("本应用") && screen.contains("本机"))
        let audio = try XCTUnwrap(info["NSMicrophoneUsageDescription"] as? String)
        XCTAssertFalse(audio.isEmpty)
        XCTAssertNotEqual(screen, audio)
        for key in ["NSCameraUsageDescription", "NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription"] {
            XCTAssertNil(info[key], key)
        }
    }

    @MainActor
    func testUnsealedRecordingNeverInheritsSavedLabelFromEarlierWriting() async throws {
        let scope = OutputScope(bookID: "demo", entryID: nil, pages: 0..<1)
        let draft = OutputDraft(archive: OutputArchive(scope: scope)) { $0 }
        var recording = OutputRecording()
        draft.edit { $0.type("先写下想法", at: 0) }
        let saved = await draft.flush()
        XCTAssertTrue(saved)
        XCTAssertNotNil(draft.saveLabel(writing: false, recording: recording))
        XCTAssertNil(draft.saveLabel(writing: true, recording: recording))

        let token = try XCTUnwrap(recording.request(.audio))
        XCTAssertTrue(recording.started(token, microphone: true, at: 0))
        XCTAssertNil(draft.saveLabel(writing: false, recording: recording))
        _ = try XCTUnwrap(recording.stop(pause: false, at: 640))
        XCTAssertNil(draft.saveLabel(writing: false, recording: recording))
        let clip = try XCTUnwrap(recording.closed(token, duration: 640, hasAudio: true))
        draft.edit { $0.append(clip) }
        XCTAssertEqual(draft.status, .pending)
        let flushed = await draft.flush()
        XCTAssertTrue(flushed)
        XCTAssertNotNil(draft.saveLabel(writing: false, recording: recording))
    }

    @MainActor
    func testCancelLateScreenSuccessStopsOnceBeforeDiscardAndReleasesRecorder() async throws {
        let capture = DeferredScreen()
        let request = try XCTUnwrap(OutputScreenRequest(capture))
        let starting = Task { try await request.start(microphone: true) }
        while capture.answer == nil { await Task.yield() }
        let first = Task { await request.close(discard: true) }
        while !capture.cancelled { await Task.yield() }
        let second = Task { await request.close(discard: true) }
        XCTAssertNil(OutputScreenRequest(DeferredScreen()))
        capture.answer?.resume(returning: true)
        _ = await first.value
        _ = await second.value
        do { _ = try await starting.value; XCTFail("不能迟到开录") }
        catch is CancellationError {}
        XCTAssertEqual(capture.events, ["请求授权", "取消", "停止", "系统确认停止", "丢弃"])
        XCTAssertNotNil(OutputScreenRequest(DeferredScreen()))
    }

    @MainActor
    func testCancelledScreenPermissionWithoutStartNeverStopsAnotherRecorder() async throws {
        let capture = DeferredScreen()
        let request = try XCTUnwrap(OutputScreenRequest(capture))
        let starting = Task { try await request.start(microphone: false) }
        while capture.answer == nil { await Task.yield() }
        let closing = Task { await request.close(discard: true) }
        while !capture.cancelled { await Task.yield() }
        capture.answer?.resume(throwing: CancellationError())
        _ = await closing.value
        _ = try? await starting.value
        XCTAssertEqual(capture.events, ["请求授权", "取消"])
        XCTAssertNotNil(OutputScreenRequest(DeferredScreen()))
    }

    func testStreamErrorWaitsForFileAndAcceptsExactlyOneSeal() throws {
        var output = OutputScreenSeal()
        XCTAssertTrue(output.interrupt())
        XCTAssertNil(output.saved)
        XCTAssertFalse(output.interrupt())
        XCTAssertTrue(output.finish(saved: true))
        XCTAssertEqual(output.saved, true)
        XCTAssertTrue(output.interrupted)
        XCTAssertFalse(output.finish(saved: false), "超时或错误不能覆盖已交回的原件")
        var timeout = OutputScreenSeal()
        XCTAssertTrue(timeout.interrupt())
        XCTAssertTrue(timeout.finish(saved: false))
        XCTAssertFalse(timeout.finish(saved: true))
        XCTAssertEqual(timeout.saved, false)
        var clean = OutputScreenSeal()
        XCTAssertTrue(clean.finish(saved: true))
        XCTAssertFalse(clean.interrupt())
        XCTAssertFalse(clean.interrupted)
    }

    func testClosingUnstartedCaptureDoesNotStartPlaybackClock() throws {
        var state = OutputRecording()
        var clock = OutputClock(elapsed: 340)
        _ = try XCTUnwrap(state.request(.screen))
        state.end()
        XCTAssertNil(state.stop(pause: false, at: clock.start(at: 15)))
        XCTAssertEqual(clock.start(at: 85), 340, "首次真实表达前的等待不能录入讲解时间线")
    }

    func testDeniedAndStaleCallbacksNeverRestart() throws {
        var state = OutputRecording()
        let denied = try XCTUnwrap(state.request(.audio))
        XCTAssertNil(state.request(.screen))
        state.cancel(denied)
        let next = try XCTUnwrap(state.request(.screen))
        XCTAssertFalse(state.started(denied, microphone: true, at: 100))
        XCTAssertTrue(state.started(next, microphone: false, at: 150))
        XCTAssertEqual(state.active?.kind, .silentScreen)
        state.cancel(denied)
        XCTAssertTrue(state.running)
        XCTAssertNil(state.closed(denied, duration: 200, hasAudio: false))
        XCTAssertEqual(state.active?.id, next)
    }

    func testPauseExcludesWaitingAndFinishClosesOnce() throws {
        var state = OutputRecording()
        let a = try XCTUnwrap(state.request(.audio))
        XCTAssertTrue(state.started(a, microphone: true, at: 250))
        XCTAssertEqual(state.recorded(at: 650), 400)
        XCTAssertEqual(state.stop(pause: true, at: 690)?.id, a)
        XCTAssertNil(state.request(.audio))
        let clip = try XCTUnwrap(state.closed(a, duration: 410, hasAudio: true))
        XCTAssertEqual(clip.start, 250)
        XCTAssertEqual(state.recorded(at: 2900), 410)
        XCTAssertEqual(state.paused, .audio)
        let b = try XCTUnwrap(state.request(.audio))
        XCTAssertTrue(state.started(b, microphone: true, at: 3200))
        XCTAssertEqual(state.recorded(at: 3500), 710)
        XCTAssertNil(state.closed(a, duration: 80, hasAudio: true))
        XCTAssertEqual(state.stop(pause: false, at: 3500)?.id, b)
        XCTAssertNil(state.stop(pause: false, at: 3500))
        let second = try XCTUnwrap(state.closed(b, duration: 310, hasAudio: true))
        XCTAssertEqual(second.start, 3200)
        XCTAssertNil(state.closed(b, duration: 310, hasAudio: true))
        XCTAssertTrue(state.idle)
    }

    func testSystemStopAndMissingAudioKeepUsableScreenAndNoAutoResume() throws {
        var state = OutputRecording()
        let id = try XCTUnwrap(state.request(.screen))
        XCTAssertTrue(state.started(id, microphone: true, at: 500))
        XCTAssertEqual(state.active?.kind, .screen)
        _ = state.stop(pause: true, at: 700)
        state.end()
        let clip = try XCTUnwrap(state.closed(id, duration: 190, hasAudio: false, interrupted: true))
        XCTAssertEqual(clip.kind, .silentScreen)
        XCTAssertTrue(clip.interrupted)
        XCTAssertTrue(state.idle)
        let next = try XCTUnwrap(state.request(.audio))
        XCTAssertFalse(state.started(next, microphone: false, at: 1000))
        XCTAssertTrue(state.idle)
        let pending = try XCTUnwrap(state.request(.screen))
        state.end()
        XCTAssertFalse(state.started(pending, microphone: true, at: 1400))
        XCTAssertTrue(state.idle)
    }
}

@MainActor
private final class DeferredScreen: OutputScreenCapture {
    var answer: CheckedContinuation<Bool, Error>?
    private(set) var cancelled = false
    private(set) var events: [String] = []

    func start(microphone: Bool) async throws -> Bool {
        events.append("请求授权")
        return try await withCheckedThrowingContinuation { answer = $0 }
    }

    func cancelSelection() {
        cancelled = true
        events.append("取消")
    }

    func stop(saving: Bool) async -> OutputScreenStop {
        events.append(saving ? "保存" : "停止")
        await Task.yield()
        events.append("系统确认停止")
        return .stopped
    }

    func discard() async { events.append("丢弃") }
}
