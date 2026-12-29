import Foundation

@MainActor
protocol OutputReplaySource: AnyObject {
    func start(microphone: Bool, movie: OutputReplayMovie) async throws -> Bool
    func stop() async -> Bool
    func releaseResources()
}

/// ReplayKit 的系统预览没有文件导出接口。在授权期间接收画面和麦克风样本，
/// 让录屏器的停止状态与本地文件的收尾互相独立。
@MainActor
final class OutputReplayCapture: OutputScreenCapture {
    private let file: URL
    private let source: any OutputReplaySource
    private var movie: OutputReplayMovie?

    init(file: URL, source: any OutputReplaySource) {
        self.file = file
        self.source = source
    }

    func start(microphone: Bool) async throws -> Bool {
        let movie = OutputReplayMovie(file: file, microphone: microphone)
        do {
            let audio = try await source.start(microphone: microphone, movie: movie)
            self.movie = movie
            if microphone && audio { movie.confirmMicrophone() }
            return microphone && audio
        } catch {
            _ = await movie.finish(saving: false)
            source.releaseResources()
            throw error
        }
    }

    // 系统确认框不能主动撤回。OutputScreenRequest 等待授权结果并传入 saving: false。
    func cancelSelection() {}

    func stop(saving: Bool) async -> OutputScreenStop {
        guard let movie else { return .noFile }
        self.movie = nil
        defer { source.releaseResources() }
        let closing = movie.beginFinishing(saving: saving)
        let stopped = await source.stop()
        // 即使系统已经停录，也要等收到的有效样本完成写入。
        guard await closing.value else { return .noFile }
        return stopped ? .stopped : .interrupted
    }

    // 取消时写入器已经清理本轮创建的临时文件。
    func discard() async {}
}
