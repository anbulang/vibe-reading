import AVFoundation
import XCTest
@testable import VibeReading

final class OutputReplayMovieTests: XCTestCase {
    @MainActor
    private final class ReplaySource: OutputReplaySource {
        let file: URL
        var samples: OutputReplayMovie?
        var lateVideo: CMSampleBuffer?
        var stops = 0
        var releases: [Bool] = []
        var denied = false
        var audioConfirmed = false
        var firstFrame: CMSampleBuffer?
        var earlyAudio: CMSampleBuffer?

        init(file: URL) { self.file = file }

        func start(microphone: Bool, movie: OutputReplayMovie) async throws -> Bool {
            if denied { throw CancellationError() }
            samples = movie
            if let firstFrame { _ = movie.appendVideo(firstFrame) }
            if let earlyAudio { _ = movie.appendMicrophone(earlyAudio) }
            return audioConfirmed
        }

        func stop() async -> Bool {
            stops += 1
            if let lateVideo { _ = samples?.appendVideo(lateVideo) }
            return false // 系统先停止，无法再次调用录屏器导出。
        }

        func releaseResources() { releases.append(FileManager.default.fileExists(atPath: file.path)) }
    }

    @MainActor
    func testReplayDenialAndCancellationReleaseWithoutPublishing() async throws {
        for denied in [true, false] {
            let file = try destination()
            let source = ReplaySource(file: file)
            source.denied = denied
            let request = try XCTUnwrap(OutputScreenRequest(OutputReplayCapture(file: file, source: source)))
            if denied {
                do { _ = try await request.start(microphone: false); XCTFail("不应开录") }
                catch is CancellationError {}
            } else {
                _ = try await request.start(microphone: false)
                let samples = try XCTUnwrap(source.samples)
                XCTAssertTrue(try samples.appendVideo(frame(300)))
                _ = await request.close(discard: true)
                _ = await request.close(discard: true)
            }
            XCTAssertEqual(source.stops, denied ? 0 : 1)
            XCTAssertEqual(source.releases, [false])
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    @MainActor
    func testAlreadyStoppedReplayStillYieldsATimedVideoForTheDraft() async throws {
        let file = try destination()
        let source = ReplaySource(file: file)
        let capture = OutputReplayCapture(file: file, source: source)
        let request = try XCTUnwrap(OutputScreenRequest(capture))
        var recording = OutputRecording()
        let id = try XCTUnwrap(recording.request(.screen))
        let sound = try await request.start(microphone: false)
        XCTAssertTrue(recording.started(id, microphone: sound, at: 700))
        let samples = try XCTUnwrap(source.samples)
        XCTAssertTrue(try samples.appendVideo(frame(300)))
        XCTAssertTrue(try samples.appendVideo(frame(315)))
        _ = try XCTUnwrap(recording.stop(pause: false, at: 1250))
        source.lateVideo = try frame(390)
        let result = await request.close(discard: false)
        XCTAssertEqual(result, .interrupted)
        XCTAssertTrue(result.canInspect)
        XCTAssertEqual(source.stops, 1)
        XCTAssertEqual(source.releases, [true], "收好片段再释放后台执行时间")
        guard FileManager.default.fileExists(atPath: file.path) else {
            return XCTFail("已收到两帧，不能因系统先停就跳过文件收尾")
        }
        let asset = AVURLAsset(url: file)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        let seconds = try await asset.load(.duration).seconds
        let clip = try XCTUnwrap(recording.closed(id, duration: Int(seconds * 1000),
                                                   hasAudio: false, interrupted: result != .stopped))
        XCTAssertTrue(clip.interrupted)
        XCTAssertEqual(clip.kind, .silentScreen)
        XCTAssertEqual(clip.start, 700)
        XCTAssertGreaterThanOrEqual(clip.duration, 500)
        XCTAssertLessThan(clip.duration, 600, "等待系统停录时抵达的帧不能写进讲解")
    }

    @MainActor
    func testReplayRequiresBothRequestedAndConfirmedAudioEvenWhenTheSourceDeliversSamples() async throws {
        let cases = [(true, false, true), (false, true, true), (true, true, false), (true, true, true)]
        for (requested, confirmed, afterStart) in cases {
            let file = try destination()
            let source = ReplaySource(file: file)
            source.audioConfirmed = confirmed
            source.firstFrame = try frame(30)
            source.earlyAudio = try microphone(30)
            let capture = OutputReplayCapture(file: file, source: source)
            let enabled = try await capture.start(microphone: requested)
            XCTAssertEqual(enabled, requested && confirmed)
            let movie = try XCTUnwrap(source.samples)
            XCTAssertTrue(try movie.appendVideo(frame(36)))
            if afterStart { XCTAssertTrue(try movie.appendMicrophone(microphone(36))) }
            _ = await capture.stop(saving: true)
            let tracks = try await AVURLAsset(url: file).loadTracks(withMediaType: .audio)
            XCTAssertEqual(tracks.count, requested && confirmed && afterStart ? 1 : 0,
                           "确认前或明确静音时送来的麦克风样本不能产生音轨")
        }
    }

    @MainActor
    func testReplayNeverClaimsAPlayableMovieThatAppearedAtTheSameDestination() async throws {
        let file = try destination()
        let source = ReplaySource(file: file)
        let capture = OutputReplayCapture(file: file, source: source)
        let request = try XCTUnwrap(OutputScreenRequest(capture))
        _ = try await request.start(microphone: false)
        let samples = try XCTUnwrap(source.samples)
        XCTAssertTrue(try samples.appendVideo(frame(300)))

        let other = OutputReplayMovie(file: file, microphone: false)
        XCTAssertTrue(try other.appendVideo(frame(60)))
        let published = await other.finish(saving: true)
        XCTAssertTrue(published)
        let original = try Data(contentsOf: file)
        let result = await request.close(discard: false)
        XCTAssertEqual(result, .noFile)
        XCTAssertFalse(result.canInspect, "不能把别的讲解片段当作本轮中断原件")
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    private func destination() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appending(path: "lecture.mp4")
    }

    private func frame(_ tick: Int64, width: Int = 160, height: Int = 120) throws -> CMSampleBuffer {
        var output: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &output), 0)
        let pixels = try XCTUnwrap(output)
        CVPixelBufferLockBaseAddress(pixels, [])
        memset(CVPixelBufferGetBaseAddress(pixels), 255, CVPixelBufferGetDataSize(pixels))
        CVPixelBufferUnlockBaseAddress(pixels, [])
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: tick, timescale: 30),
                                        decodeTimeStamp: .invalid)
        return try CMSampleBuffer(imageBuffer: pixels, formatDescription: CMVideoFormatDescription(imageBuffer: pixels),
                                  sampleTiming: timing)
    }

    func testInterruptionKeepsFrameSpacingAndFitsRotatedFramesToFirstCanvas() async throws {
        let file = try destination()
        let movie = OutputReplayMovie(file: file, microphone: false)
        XCTAssertTrue(try movie.appendVideo(frame(300)))
        XCTAssertTrue(try movie.appendVideo(frame(299)))
        XCTAssertTrue(try movie.appendVideo(frame(300)))
        XCTAssertTrue(try movie.appendVideo(frame(315, width: 241, height: 121), orientation: .right))
        async let closing = movie.finish(saving: true)
        let saved = await movie.finish(saving: true)
        let closed = await closing
        XCTAssertEqual(saved, closed)
        XCTAssertTrue(try movie.appendVideo(frame(330)))
        guard saved else { return XCTFail("系统停录后，已接收的样本仍应能单独保存") }
        let asset = AVURLAsset(url: file)
        let video = try await asset.loadTracks(withMediaType: .video)
        let formats = try await XCTUnwrap(video.first).load(.formatDescriptions)
        XCTAssertEqual(formats.first?.mediaSubType.rawValue, kCMVideoCodecType_H264)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0.5)
        XCTAssertLessThan(duration.seconds, 0.6)
        let images = AVAssetImageGenerator(asset: asset)
        images.requestedTimeToleranceBefore = .zero
        images.requestedTimeToleranceAfter = .zero
        let last = try await images.image(at: CMTime(value: 15, timescale: 30))
        XCTAssertEqual(last.actualTime.seconds, 0.5, accuracy: 0.01)
        XCTAssertEqual(last.image.width, 160)
        let stripe = try XCTUnwrap(CGContext(data: nil, width: 160, height: 120, bitsPerComponent: 8, bytesPerRow: 160,
                                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        stripe.draw(last.image, in: CGRect(x: 0, y: 0, width: 160, height: 120))
        let row = Data(bytes: try XCTUnwrap(stripe.data).advanced(by: 60 * 160), count: 160)
        XCTAssertLessThan(row[12], 24, "转到竖屏后应保持比例并填黑两侧")
        XCTAssertGreaterThan(row[80], 230)
    }

    private func microphone(_ tick: Int64, rate: Int32 = 48_000) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate),
                                                 channels: 1, interleaved: true))
        let count = Int(rate / 10)
        let samples = try CMBlockBuffer(length: count * 2, flags: .assureMemoryNow)
        try samples.withUnsafeMutableBytes { bytes in
            let pcm = bytes.bindMemory(to: Int16.self)
            for i in pcm.indices { pcm[i] = i % 64 < 32 ? 4_000 : -4_000 }
        }
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                        presentationTimeStamp: CMTime(value: tick, timescale: 30),
                                        decodeTimeStamp: .invalid)
        return try CMSampleBuffer(dataBuffer: samples, formatDescription: format.formatDescription, numSamples: count,
                                  sampleTimings: [timing], sampleSizes: [2])
    }

    func testMicrophoneMakesDecodableAACOnlyWhenEnabled() async throws {
        for enabled in [true, false] {
            let file = try destination()
            let movie = OutputReplayMovie(file: file, microphone: enabled)
            movie.confirmMicrophone()
            XCTAssertTrue(try movie.appendMicrophone(microphone(27)))
            XCTAssertTrue(try movie.appendVideo(frame(30)))
            XCTAssertTrue(try movie.appendMicrophone(microphone(30)))
            XCTAssertTrue(try movie.appendMicrophone(microphone(27)))
            XCTAssertTrue(try movie.appendVideo(frame(33)))
            XCTAssertTrue(try movie.appendMicrophone(microphone(33, rate: 44_100)))
            XCTAssertTrue(try movie.appendVideo(frame(36)))
            let saved = await movie.finish(saving: true)
            XCTAssertTrue(saved)
            guard saved else { continue }
            let asset = AVURLAsset(url: file)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(tracks.count, enabled ? 1 : 0)
            guard enabled, let track = tracks.first else { continue }
            let formats = try await track.load(.formatDescriptions)
            XCTAssertEqual(formats.first?.mediaSubType.rawValue, kAudioFormatMPEG4AAC)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            let decoded = try XCTUnwrap(output.copyNextSampleBuffer())
            var count = decoded.numSamples
            while let part = output.copyNextSampleBuffer() { count += part.numSamples }
            XCTAssertGreaterThan(count, 8_000, "更换采样率后仍可解出两段各约 100 ms 的音频")
        }
    }

    func testOneFrameWithMissingMicrophoneHasDurationAndNoPhantomAudioTrack() async throws {
        let file = try destination()
        let movie = OutputReplayMovie(file: file, microphone: true)
        movie.confirmMicrophone()
        XCTAssertTrue(try movie.appendVideo(frame(30, width: 161, height: 121), orientation: .right))
        let saved = await movie.finish(saving: true)
        guard saved else { return XCTFail("中断前只有一帧也要保留") }
        let asset = AVURLAsset(url: file)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0)
        let images = AVAssetImageGenerator(asset: asset)
        images.appliesPreferredTrackTransform = true
        let image = try await images.image(at: .zero).image
        XCTAssertLessThan(image.width, image.height)
        XCTAssertEqual(image.width % 2, 0)
        XCTAssertEqual(image.height % 2, 0)
    }

    func testDiscardAndAudioOnlyNeverPublishEvenAfterLateVideoOrRepeatedClose() async throws {
        for discard in [true, false] {
            let file = try destination()
            let movie = OutputReplayMovie(file: file, microphone: true)
            movie.confirmMicrophone()
            if discard { XCTAssertTrue(try movie.appendVideo(frame(30))) }
            XCTAssertTrue(try movie.appendMicrophone(microphone(30)))
            let saved = await movie.finish(saving: !discard)
            XCTAssertFalse(saved)
            XCTAssertTrue(try movie.appendVideo(frame(31)))
            let retried = await movie.finish(saving: true)
            XCTAssertFalse(retried)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), [])
        }
    }

    func testDestinationCollisionNeverOverwritesOrDeletesExistingClip() async throws {
        let file = try destination()
        let existing = Data("已保存".utf8)
        try existing.write(to: file)
        let movie = OutputReplayMovie(file: file, microphone: false)
        XCTAssertFalse(try movie.appendVideo(frame(30)))
        let saved = await movie.finish(saving: true)
        XCTAssertFalse(saved)
        let discarded = await movie.finish(saving: false)
        XCTAssertFalse(discarded)
        XCTAssertEqual(try Data(contentsOf: file), existing)
    }

    func testDestinationAppearingDuringRecordingKeepsOriginalAndCleansStagingFile() async throws {
        let file = try destination()
        let movie = OutputReplayMovie(file: file, microphone: false)
        XCTAssertTrue(try movie.appendVideo(frame(30)))
        let existing = Data("已保存".utf8)
        try existing.write(to: file, options: .withoutOverwriting)
        let saved = await movie.finish(saving: true)
        XCTAssertFalse(saved)
        XCTAssertEqual(try Data(contentsOf: file), existing)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path),
                       [file.lastPathComponent])
    }

    func testOpenFailureInMissingFolderLeavesNoClip() async throws {
        let file = try destination()
        let movie = OutputReplayMovie(file: file.appending(path: "missing.mp4"), microphone: false)
        XCTAssertFalse(try movie.appendVideo(frame(30)))
        let saved = await movie.finish(saving: true)
        XCTAssertFalse(saved)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), [])
    }

    func testMissingMicrophoneDoesNotBlockLaterVideoFrames() async throws {
        let file = try destination()
        let movie = OutputReplayMovie(file: file, microphone: true)
        movie.confirmMicrophone()
        for tick: Int64 in [30, 60, 120, 180] {
            XCTAssertTrue(try movie.appendVideo(frame(tick)))
        }
        let saved = await movie.finish(saving: true)
        guard saved else { return XCTFail("等待声音不能阻止画面写入") }
        let asset = AVURLAsset(url: file)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 5)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(tracks.isEmpty)
    }
}
