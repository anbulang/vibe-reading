import AVFoundation
import CoreImage

/// ReplayKit 的回调同步交样本，不把逐帧工作派到主线程。锁串行化两个来源与关闭的交接，
/// 一旦有 closing，后续样本都忽略，只有首次关闭的任务还能访问写入器。
final class OutputReplayMovie: @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    private let microphone: Bool
    private var microphoneConfirmed = false
    private var closing: Task<Bool, Never>?
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var pool: CVPixelBufferPool?
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var canvas = CGRect.zero
    private var start = CMTime.invalid
    private var lastVideo = CMTime.negativeInfinity
    private var lastAudio = CMTime.negativeInfinity
    private var failed = false

    init(file: URL, microphone: Bool) {
        self.file = file
        self.microphone = microphone
    }

    func appendVideo(_ buffer: CMSampleBuffer, orientation: CGImagePropertyOrientation = .up) -> Bool {
        lock.withLock {
            guard closing == nil else { return true }
            guard !failed else { return false }
            guard buffer.isValid, CMSampleBufferDataIsReady(buffer), let pixels = buffer.imageBuffer else { return true }
            let time = buffer.presentationTimeStamp
            guard time.isNumeric, time > lastVideo else { return true }
            let image = CIImage(cvPixelBuffer: pixels).oriented(orientation)
            if writer == nil { open(size: image.extent.size, at: time) }
            guard writer?.status == .writing, let video, let pool else { failed = true; return false }
            guard video.isReadyForMoreMediaData else { return true }

            var output: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess,
                  let output else { return true }
            // 整段共用首帧的画布。转屏或窗口变小时，等比缩放并填黑空白。
            let fit = AVMakeRect(aspectRatio: image.extent.size, insideRect: canvas)
            let transform = CGAffineTransform(translationX: fit.minX, y: fit.minY)
                .scaledBy(x: fit.width / image.extent.width, y: fit.height / image.extent.height)
            let frame = image.transformed(by: transform).composited(over: CIImage(color: .black).cropped(to: canvas))
            context.render(frame, to: output)

            // 没有下一帧时，不能依靠帧间距推导时长。
            let duration = buffer.duration.isNumeric && buffer.duration > .zero
                ? buffer.duration : CMTime(value: 1, timescale: 30)
            let timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: time, decodeTimeStamp: .invalid)
            guard let sample = try? CMSampleBuffer(imageBuffer: output,
                                                    formatDescription: CMVideoFormatDescription(imageBuffer: output),
                                                    sampleTiming: timing),
                  video.append(sample) else { failed = true; return false }
            lastVideo = time
            return true
        }
    }

    /// 开始采样与系统确认不是同一个回调。确认前的声音不缓存、不写入。
    func confirmMicrophone() {
        lock.withLock { microphoneConfirmed = microphone }
    }

    func appendMicrophone(_ buffer: CMSampleBuffer) -> Bool {
        lock.withLock {
            guard closing == nil, microphoneConfirmed, let audio else { return true }
            guard !failed, writer?.status == .writing else { return false }
            guard lastVideo.isNumeric, buffer.isValid, CMSampleBufferDataIsReady(buffer), buffer.numSamples > 0,
                  let format = buffer.formatDescription, format.mediaType == .audio,
                  format.mediaSubType.rawValue == kAudioFormatLinearPCM, buffer.dataBuffer != nil else { return true }
            let time = buffer.presentationTimeStamp
            guard time.isNumeric, time >= start, time > lastAudio, audio.isReadyForMoreMediaData else { return true }
            guard audio.append(buffer) else { failed = true; return false }
            lastAudio = time
            return true
        }
    }

    private func open(size: CGSize, at time: CMTime) {
        let temporary = file.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).mp4")
        guard file.isFileURL, (try? AtomicFiles.checkType(file, .typeRegular)) == false,
              (try? AtomicFiles.checkType(temporary, .typeRegular)) == false,
              let writer = try? AVAssetWriter(outputURL: temporary, fileType: .mp4) else { return }
        // 在启动之前接管本次临时文件。即使 startWriting 失败，关闭时也能清理。
        self.writer = writer
        let scale = min(1, 1920 / max(size.width, size.height))
        let width = max(2, Int(size.width * scale / 2) * 2)
        let height = max(2, Int(size.height * scale / 2) * 2)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess,
              writer.canAdd(video) else { return }
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        if microphone {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1
            ])
            if writer.canAdd(audio) {
                audio.expectsMediaDataInRealTime = true
                writer.add(audio)
                self.audio = audio
            }
        }
        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: time)
        self.video = video
        canvas = CGRect(x: 0, y: 0, width: width, height: height)
        start = time
    }

    /// 先同步拒收迟到样本，再让录屏器停录和文件写入并行收尾。
    func beginFinishing(saving: Bool) -> Task<Bool, Never> {
        lock.withLock {
            if let closing { return closing }
            let task = Task { await seal(saving: saving) }
            closing = task
            return task
        }
    }

    func finish(saving: Bool) async -> Bool {
        await beginFinishing(saving: saving).value
    }

    private func seal(saving: Bool) async -> Bool {
        guard let writer else { return false }
        defer {
            if (try? AtomicFiles.checkType(writer.outputURL, .typeRegular)) == true {
                try? FileManager.default.removeItem(at: writer.outputURL)
            }
        }
        guard saving, lastVideo.isNumeric, writer.status == .writing else {
            writer.cancelWriting()
            return false
        }
        video?.markAsFinished()
        audio?.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { return false }
        do {
            try FileManager.default.moveItem(at: writer.outputURL, to: file)
            return true
        } catch { return false }
    }
}
