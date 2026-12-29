import Foundation
import Observation

@MainActor @Observable
final class OutputSessionLifecycle {
    private let draft: OutputDraft
    private var clock: OutputClock
    private var saving: Task<Bool, Never>?
    private var inBackground = false
    private var closing = false
    var busy: Bool { saving != nil || inBackground || closing }

    init(draft: OutputDraft) {
        self.draft = draft
        clock = OutputClock(elapsed: draft.editor.elapsed)
    }

    func time(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        max(draft.editor.elapsed, clock.read(at: uptime))
    }

    func startTimeline(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        guard !closing, !inBackground else { return time(at: uptime) }
        return max(draft.editor.elapsed, clock.start(at: uptime))
    }

    func resetClock() {
        clock = OutputClock(elapsed: draft.editor.elapsed)
    }

    func leave() async -> Bool {
        guard await draft.flush() else { return false }
        resetClock()
        return true
    }

    @discardableResult
    func perform(_ operation: @escaping @MainActor () async -> Bool) async -> Bool {
        guard !busy else { return false }
        let task = Task {
            defer { saving = nil }
            return await operation()
        }
        saving = task
        return await task.value
    }

    /// 先停录，再等正在进行的离开、完成或重试。只有收尾完成且已回前台才开放编辑。
    func background(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime,
                    _ close: @escaping @MainActor (Bool) async -> Void) -> Task<Void, Never>? {
        guard !inBackground else { return nil }
        inBackground = true
        guard !closing else { return nil }
        closing = true
        clock = OutputClock(elapsed: time(at: uptime))
        let pending = saving
        return Task {
            await close(pending != nil)
            _ = await pending?.value
            resetClock()
            closing = false
        }
    }

    func resume() { inBackground = false }
}
