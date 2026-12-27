import XCTest
@testable import VibeReading

final class OutputRecordingTests: XCTestCase {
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
