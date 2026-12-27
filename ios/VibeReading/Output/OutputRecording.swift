import Foundation

/// 读提示或恢复草稿时先不走时。只有真实输入和系统确认开录才让时间线向前走。
struct OutputClock {
    let elapsed: Int
    private var origin: TimeInterval?

    init(elapsed: Int) { self.elapsed = elapsed }

    func read(at uptime: TimeInterval) -> Int {
        guard let origin else { return elapsed }
        return elapsed + max(0, Int(((uptime - origin) * 1000).rounded()))
    }

    mutating func start(at uptime: TimeInterval) -> Int {
        if origin == nil { origin = uptime }
        return read(at: uptime)
    }
}

/// 每次继续都是一个新文件。只有拿到当前片段的身份，才能开录或结算。
struct OutputRecording: Equatable, Sendable {
    enum Input: Equatable, Sendable { case audio, screen }
    struct Segment: Equatable, Sendable {
        let id: UUID
        let input: Input
        let kind: OutputClip.Kind
        let start: Int
    }
    private enum Phase: Equatable, Sendable {
        case idle
        case preparing(UUID, Input, resuming: Bool)
        case running(Segment)
        case closing(Segment, until: Int, pause: Bool)
        case paused(Input)
    }
    private var phase = Phase.idle
    private var carried = 0
    var idle: Bool { phase == .idle }
    var pending: UUID? {
        if case .preparing(let id, _, _) = phase { return id }
        return nil
    }
    var active: Segment? {
        switch phase {
        case .running(let item), .closing(let item, _, _): item
        default: nil
        }
    }
    var running: Bool {
        if case .running = phase { return true }
        return false
    }
    var paused: Input? {
        if case .paused(let input) = phase { return input }
        return nil
    }

    func recorded(at time: Int) -> Int {
        switch phase {
        case .running(let item): carried + max(0, time - item.start)
        case .closing(let item, let until, _): carried + max(0, until - item.start)
        default: carried
        }
    }

    mutating func request(_ input: Input) -> UUID? {
        guard idle || paused == input else { return nil }
        let id = UUID()
        phase = .preparing(id, input, resuming: !idle)
        return id
    }

    mutating func cancel(_ id: UUID) {
        guard case .preparing(id, let input, let resuming) = phase else { return }
        phase = resuming ? .paused(input) : .idle
    }

    mutating func started(_ id: UUID, microphone: Bool, at time: Int) -> Bool {
        guard case .preparing(id, let input, _) = phase else { return false }
        if input == .audio && !microphone { cancel(id); return false }
        let kind: OutputClip.Kind = input == .audio ? .audio : (microphone ? .screen : .silentScreen)
        phase = .running(Segment(id: id, input: input, kind: kind, start: max(0, time)))
        return true
    }

    mutating func stop(pause: Bool, at time: @autoclosure () -> Int) -> Segment? {
        guard case .running(let item) = phase else { return nil }
        phase = .closing(item, until: time(), pause: pause)
        return item
    }

    /// 离开或完成与暂停相遇时，只关一次文件，且不留下等待继续的状态。
    mutating func end() {
        switch phase {
        case .closing(let item, let time, _): phase = .closing(item, until: time, pause: false)
        case .running: break
        default: self = .init()
        }
    }

    mutating func closed(_ id: UUID, duration: Int, hasAudio: Bool, interrupted: Bool = false) -> OutputClip? {
        guard case .closing(let item, _, let pause) = phase, item.id == id else { return nil }
        guard duration > 0, duration < Int.max / 2, item.input == .screen || hasAudio else {
            self = .init()
            return nil
        }
        let kind: OutputClip.Kind = item.kind == .screen && !hasAudio ? .silentScreen : item.kind
        if pause && !interrupted {
            carried += duration
            phase = .paused(item.input)
        } else { self = .init() }
        return .init(id: id, kind: kind, start: item.start, duration: duration, interrupted: interrupted)
    }
}

extension OutputClip {
    static func timestamp(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
