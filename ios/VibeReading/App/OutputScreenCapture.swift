import CoreMedia
import Foundation
import ImageIO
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
    return OutputReplayCapture(file: file, source: ReplayScreenSource(interrupted: interrupted))
}

@available(iOS, introduced: 18.0, deprecated: 27.0)
@MainActor
private final class ReplayScreenSource: NSObject, OutputReplaySource, RPScreenRecorderDelegate {
    private let recorder = RPScreenRecorder.shared()
    private let interrupted: @MainActor () -> Void
    private var didInterrupt = false
    private var systemStopped = false
    private var background: OutputBackgroundTime?

    init(interrupted: @escaping @MainActor () -> Void) {
        self.interrupted = interrupted
    }

    func start(microphone: Bool, movie: OutputReplayMovie) async throws -> Bool {
        guard recorder.isAvailable, !recorder.isRecording else { throw OutputCaptureError.unavailable }
        recorder.isMicrophoneEnabled = microphone
        recorder.isCameraEnabled = false
        recorder.delegate = self
        background = OutputBackgroundTime("收好讲解录屏")
        // 在 ReplayKit 回调内消费样本，不把像素缓冲排到主线程。忽略应用播放声。
        let receive: @Sendable (CMSampleBuffer, RPSampleBufferType, Error?) -> Void = { [weak self] sample, type, error in
            if error == nil {
                switch type {
                case .video:
                    let value = CMGetAttachment(sample, key: RPVideoSampleOrientationKey as CFString,
                                                attachmentModeOut: nil) as? NSNumber
                    let orientation = value.flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
                    if movie.appendVideo(sample, orientation: orientation) { return }
                case .audioMic:
                    if !microphone || movie.appendMicrophone(sample) { return }
                default: return
                }
            }
            Task { @MainActor [weak self] in self?.interrupt() }
        }
        try await recorder.startCapture(handler: receive)
        return microphone && recorder.isMicrophoneEnabled
    }

    func stop() async -> Bool {
        guard recorder.delegate === self else { return false }
        guard !systemStopped, recorder.isRecording else { return false }
        let stopped = await withCheckedContinuation { next in
            recorder.stopCapture { error in next.resume(returning: error == nil) }
        }
        return stopped && !didInterrupt
    }

    func releaseResources() {
        if recorder.delegate === self { recorder.delegate = nil }
        background?.end()
        background = nil
    }

    private func interrupt() {
        guard !didInterrupt else { return }
        didInterrupt = true
        interrupted()
    }

    nonisolated func screenRecorder(_ screenRecorder: RPScreenRecorder,
                                    didStopRecordingWith previewViewController: RPPreviewViewController?,
                                    error: (any Error)?) {
        Task { @MainActor [weak self] in
            self?.systemStopped = true
            self?.interrupt()
        }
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

    func stop(saving: Bool) async -> OutputScreenStop {
        if let saved = seal.saved { return saved && !seal.interrupted ? .stopped : .interrupted }
        guard let stream, stopping == nil else { return .noFile }
        let complete = await withCheckedContinuation { next in
            stopping = next
            waitForFile()
            if !seal.interrupted {
                stream.stopCapture { [weak self] error in
                    if error != nil { Task { @MainActor in self?.streamInterrupted() } }
                }
            }
        }
        return complete ? .stopped : .interrupted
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
