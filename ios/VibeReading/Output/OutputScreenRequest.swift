import Foundation

@MainActor
protocol OutputScreenCapture: AnyObject {
    func start(microphone: Bool) async throws -> Bool
    func cancelSelection()
    func stop(saving: Bool) async -> Bool
    func discard() async
}

@MainActor
final class OutputScreenRequest {
    private static weak var owner: OutputScreenRequest?
    private let capture: any OutputScreenCapture
    private var opening: Task<Bool, Error>?
    private var closing: Task<Bool, Never>?

    init?(_ capture: any OutputScreenCapture) {
        guard Self.owner == nil else { return nil }
        self.capture = capture
        Self.owner = self
    }

    func start(microphone: Bool) async throws -> Bool {
        guard opening == nil, closing == nil else { throw CancellationError() }
        let work = Task {
            try Task.checkCancellation()
            return try await capture.start(microphone: microphone)
        }
        opening = work
        do {
            let sound = try await work.value
            guard closing == nil else { throw CancellationError() }
            return sound
        } catch {
            if closing == nil, Self.owner === self { Self.owner = nil }
            throw error
        }
    }

    func close(discard: Bool) async -> Bool {
        if let closing { return await closing.value }
        let work = Task {
            defer { if Self.owner === self { Self.owner = nil } }
            if discard {
                opening?.cancel()
                capture.cancelSelection()
            }
            guard let opening, (try? await opening.value) != nil else { return false }
            // ReplayKit 的授权窗口无法由应用撤回。迟到的成功也要先停，等回调后再丢弃。
            let stopped = await capture.stop(saving: !discard)
            if discard { await capture.discard() }
            return stopped
        }
        closing = work
        return await work.value
    }
}

struct OutputScreenSeal {
    private(set) var saved: Bool?
    private(set) var interrupted = false

    mutating func interrupt() -> Bool {
        guard saved == nil, !interrupted else { return false }
        interrupted = true
        return true
    }

    mutating func finish(saved: Bool) -> Bool {
        guard self.saved == nil else { return false }
        self.saved = saved
        return true
    }
}
