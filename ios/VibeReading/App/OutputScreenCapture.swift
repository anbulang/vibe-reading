import Foundation
@preconcurrency import ReplayKit
#if compiler(>=6.4) && canImport(ScreenCaptureKit)
@preconcurrency import ScreenCaptureKit
#endif

enum OutputCaptureError: LocalizedError {
    case unavailable, microphone, interrupted

    var errorDescription: String? {
        switch self {
        case .unavailable: "暂时无法开始录制。可以继续书写，稍后再试。"
        case .microphone: "麦克风不可用。可在系统设置中允许麦克风，或直接写下讲解。"
        case .interrupted: "录制中断，已保留可用的片段。"
        }
    }
}

@MainActor
func outputScreenCapture(file: URL, interrupted: @escaping @MainActor () -> Void) -> any OutputScreenCapture {
    #if compiler(>=6.4) && canImport(ScreenCaptureKit)
    if #available(iOS 27, *) { return AppScreenCapture(file: file, interrupted: interrupted) }
    #endif
    return ReplayScreenCapture(file: file, interrupted: interrupted)
}

@available(iOS, introduced: 18.0, deprecated: 27.0)
@MainActor
private final class ReplayScreenCapture: NSObject, OutputScreenCapture, RPScreenRecorderDelegate {
    private let recorder = RPScreenRecorder.shared()
    private let file: URL
    private let interrupted: @MainActor () -> Void
    private var canDiscard = false

    init(file: URL, interrupted: @escaping @MainActor () -> Void) {
        self.file = file
        self.interrupted = interrupted
    }

    func start(microphone: Bool) async throws -> Bool {
        guard recorder.isAvailable, !recorder.isRecording else { throw OutputCaptureError.unavailable }
        recorder.isMicrophoneEnabled = microphone
        recorder.isCameraEnabled = false
        recorder.delegate = self
        do {
            try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
                recorder.startRecording { error in
                    if let error { next.resume(throwing: error) }
                    else { next.resume() }
                }
            }
            return microphone && recorder.isMicrophoneEnabled
        } catch {
            if recorder.delegate === self { recorder.delegate = nil }
            throw error
        }
    }

    // 已弹出的系统确认框没有撤回接口。OutputScreenRequest 持有本轮直至收到系统答复。
    func cancelSelection() {}

    func stop(saving: Bool) async -> Bool {
        guard recorder.delegate === self else { return false }
        defer { if recorder.delegate === self { recorder.delegate = nil } }
        if !saving {
            let stopped = await withCheckedContinuation { next in
                recorder.stopRecording { _, error in next.resume(returning: error == nil) }
            }
            canDiscard = true
            return stopped
        }
        guard recorder.isRecording else { return false }
        do {
            try await recorder.stopRecording(withOutput: file)
            return true
        } catch { return false }
    }

    func discard() async {
        guard canDiscard else { return }
        canDiscard = false
        await withCheckedContinuation { next in recorder.discardRecording { next.resume() } }
    }

    nonisolated func screenRecorder(_ screenRecorder: RPScreenRecorder,
                                    didStopRecordingWith previewViewController: RPPreviewViewController?,
                                    error: (any Error)?) {
        Task { @MainActor [weak self] in self?.interrupted() }
    }
}

#if compiler(>=6.4) && canImport(ScreenCaptureKit)
@available(iOS 27, *)
@MainActor
private final class AppScreenCapture: NSObject, OutputScreenCapture, SCContentSharingPickerObserver,
                                      SCStreamDelegate, SCRecordingOutputDelegate {
    private let picker = SCContentSharingPicker.shared
    private let file: URL
    private let interrupted: @MainActor () -> Void
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var starting: CheckedContinuation<Bool, Error>?
    private var stopping: CheckedContinuation<Bool, Never>?
    private var microphone = false
    private var seal = OutputScreenSeal()
    private var timeout: Task<Void, Never>?

    init(file: URL, interrupted: @escaping @MainActor () -> Void) {
        self.file = file
        self.interrupted = interrupted
    }

    func start(microphone: Bool) async throws -> Bool {
        guard picker.isAvailable else { throw OutputCaptureError.unavailable }
        var config = SCContentSharingPickerConfiguration()
        config.showsMicrophoneControl = microphone
        config.showsCameraControl = false
        picker.defaultConfiguration = config
        self.microphone = microphone
        return try await withCheckedThrowingContinuation { next in
            starting = next
            picker.add(self)
            picker.isActive = true
            // 只允许选本应用，不弹出其他应用或整机共享入口。
            picker.presentForCurrentApplication()
        }
    }

    private func selected(_ filter: SCContentFilter) {
        guard starting != nil, stream == nil else { return }
        microphone = microphone && filter.isMicrophoneEnabled
        let config = SCStreamConfiguration()
        let rect = filter.contentRect
        if rect.width > 0, rect.height > 0 {
            let scale = min(CGFloat(filter.pointPixelScale), 1920 / max(rect.width, rect.height))
            config.width = max(2, Int(rect.width * scale / 2) * 2)
            config.height = max(2, Int(rect.height * scale / 2) * 2)
        }
        config.capturesAudio = false
        let target = SCRecordingOutputConfiguration()
        target.outputURL = file
        target.outputFileType = .mp4
        let output = SCRecordingOutput(configuration: target, delegate: self)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        self.stream = stream
        self.output = output
        do {
            try stream.addRecordingOutput(output)
            stream.startCapture { [weak self] error in
                if error != nil { Task { @MainActor in self?.complete(false) } }
            }
        } catch { complete(false) }
    }

    func cancelSelection() {
        // 选完应用后若系统正在开录，等待交回结果，由本轮请求负责停止、清理。
        guard starting != nil, stream == nil else { return }
        complete(false, cancelled: true)
    }

    func discard() async {
        if (try? AtomicFiles.checkType(file, .typeRegular)) == true {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func stop(saving: Bool) async -> Bool {
        if let saved = seal.saved { return saved && !seal.interrupted }
        guard let stream, stopping == nil else { return false }
        return await withCheckedContinuation { next in
            stopping = next
            waitForFile()
            if !seal.interrupted {
                stream.stopCapture { [weak self] error in
                    if error != nil { Task { @MainActor in self?.streamInterrupted() } }
                }
            }
        }
    }

    private func waitForFile() {
        guard timeout == nil else { return }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.complete(false) }
        }
    }

    private func streamInterrupted() {
        // 收到流停止通知后，文件可能仍在写。保留 output，直到文件回调或等待超时。
        guard seal.interrupt() else { return }
        waitForFile()
        if stopping == nil { interrupted() }
    }

    private func complete(_ saved: Bool, cancelled: Bool = false) {
        guard seal.finish(saved: saved) else { return }
        timeout?.cancel()
        picker.remove(self)
        picker.isActive = false
        if !saved && !seal.interrupted { stream?.stopCapture(completionHandler: nil) }
        output = nil
        stream = nil
        if let pending = starting {
            starting = nil
            if saved {
                pending.resume(returning: microphone)
                interrupted()
            } else if cancelled { pending.resume(throwing: CancellationError()) }
            else { pending.resume(throwing: OutputCaptureError.unavailable) }
        } else if let closing = stopping {
            stopping = nil
            closing.resume(returning: saved && !seal.interrupted)
        } else { interrupted() }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in self?.cancelSelection() }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                                         for stream: SCStream?) {
        Task { @MainActor [weak self] in self?.selected(filter) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor [weak self] in self?.complete(false) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor [weak self] in self?.streamInterrupted() }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor [weak self] in
            guard let self, let next = self.starting else { return }
            self.starting = nil
            next.resume(returning: self.microphone)
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor [weak self] in self?.complete(false) }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor [weak self] in self?.complete(true) }
    }
}
#endif
