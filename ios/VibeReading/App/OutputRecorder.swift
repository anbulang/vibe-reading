import AVFoundation
import Observation
import UIKit

@MainActor @Observable
final class OutputRecorder: NSObject, AVAudioRecorderDelegate {
    private(set) var state = OutputRecording()
    var notice: String?
    @ObservationIgnored var time: () -> Int = { 0 }
    @ObservationIgnored var receive: (OutputClip?, Int) -> Void = { _, _ in }
    private let library: BookLibrary
    private let scope: OutputScope
    @ObservationIgnored private var audio: AVAudioRecorder?
    private(set) var cancelling = false
    @ObservationIgnored private var screen: OutputScreenRequest?
    @ObservationIgnored private var interruptedDuringStart: UUID?
    @ObservationIgnored private var destination: URL?
    @ObservationIgnored private var closing: Task<Void, Never>?

    init(library: BookLibrary, scope: OutputScope) {
        self.library = library
        self.scope = scope
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    func start(_ input: OutputRecording.Input) async {
        guard closing == nil, let id = state.request(input) else { return }
        notice = nil
        interruptedDuringStart = nil
        let name = OutputClip(id: id, kind: input == .audio ? .audio : .screen, start: 0, duration: 0)
        do {
            let url = try await library.outputMediaURL(for: scope, clip: name, creating: true)
            guard state.pending == id else { return }
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard state.pending == id else { return }
            let microphone = allowed && AVAudioSession.sharedInstance().isInputAvailable
            destination = url
            let hasSound: Bool
            if input == .audio {
                guard microphone else { throw OutputCaptureError.microphone }
                try beginAudio(url)
                hasSound = true
            } else {
                let capture = outputScreenCapture(file: url) { [weak self] in self?.interrupt(id: id) }
                guard let request = OutputScreenRequest(capture) else { throw OutputCaptureError.unavailable }
                screen = request
                hasSound = try await request.start(microphone: microphone)
                guard state.pending == id, !cancelling else { return }
            }
            guard state.started(id, microphone: hasSound, at: time()) else { return }
            if !hasSound { notice = "本段仅录画面，不含麦克风声音。" }
            if interruptedDuringStart == id { interrupt(id: id) }
        } catch {
            guard state.pending == id, !cancelling else { return }
            state.cancel(id)
            if input == .audio { releaseAudio() }
            screen = nil
            destination = nil
            if !(error is CancellationError) {
                notice = (error as? OutputCaptureError)?.errorDescription ?? OutputCaptureError.unavailable.errorDescription
            }
        }
    }

    private func beginAudio(_ url: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        guard recorder.record() else { throw OutputCaptureError.microphone }
        audio = recorder
    }

    private func releaseAudio() {
        audio?.delegate = nil
        audio?.stop()
        audio = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func stop(pause: Bool = false, interrupted: Bool = false) async {
        if let closing {
            if !pause && !cancelling { state.end() }
            await closing.value
            return
        }
        if !pause, state.pending != nil, let screen {
            cancelling = true
            let work = Task {
                _ = await screen.close(discard: true)
                self.screen = nil
                destination = nil
                state.end()
                cancelling = false
            }
            closing = work
            await work.value
            closing = nil
            return
        }
        if !pause { state.end() }
        guard let segment = state.stop(pause: pause, at: time()), let url = destination else { return }
        let work = Task { await self.close(segment, file: url, interrupted: interrupted) }
        closing = work
        await work.value
        closing = nil
    }

    private func close(_ segment: OutputRecording.Segment, file: URL, interrupted: Bool) async {
        if segment.input == .audio { releaseAudio() }
        let result = await screen?.close(discard: false) ?? .stopped
        screen = nil
        destination = nil
        let incomplete = interrupted || result != .stopped
        let info = result.canInspect ? await Self.inspect(file, video: segment.input == .screen)
                                     : (duration: 0, audio: false)
        let clip = state.closed(segment.id, duration: info.duration, hasAudio: info.audio, interrupted: incomplete)
        if clip == nil { notice = "这段录制未能保存。其他片段和书写仍保留。" }
        else if incomplete { notice = OutputCaptureError.interrupted.errorDescription }
        else if clip?.kind == .silentScreen { notice = "已保存画面，本段不含麦克风声音。" }
        receive(clip, segment.start)
    }

    private static func inspect(_ url: URL, video: Bool) async -> (duration: Int, audio: Bool) {
        do {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0, duration < Double(Int.max / 2000) else { return (0, false) }
            if video, try await asset.loadTracks(withMediaType: .video).isEmpty { return (0, false) }
            let audio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
            return (max(1, Int((duration * 1000).rounded())), audio)
        } catch { return (0, false) }
    }

    private func interrupt(id: UUID) {
        if id == state.pending {
            interruptedDuringStart = id
            return
        }
        guard id == state.active?.id, state.running else { return }
        Task { @MainActor in
            guard id == state.active?.id else { return }
            await stop(interrupted: true)
        }
    }

    @objc private nonisolated func interrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        Task { @MainActor [weak self] in
            guard let self, let id = self.state.active?.id else { return }
            self.interrupt(id: id)
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let identity = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, let current = self.audio, ObjectIdentifier(current) == identity,
                  let id = self.state.active?.id else { return }
            self.interrupt(id: id)
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        audioRecorderDidFinishRecording(recorder, successfully: false)
    }
}
