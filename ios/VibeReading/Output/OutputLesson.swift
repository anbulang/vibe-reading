import Foundation
import PencilKit

/// 标题、章节序号、整理次数都不能标识一次输出。删书重导会更换 entryID。
struct OutputScope: Hashable, Codable, Sendable {
    let bookID: String
    let entryID: UUID?
    let pages: Range<Int>

    init(bookID: String, entryID: UUID?, pages: Range<Int>) {
        self.bookID = bookID
        self.entryID = entryID
        self.pages = pages
    }

    init(_ review: OrganizationReview) {
        self.init(bookID: review.book.id, entryID: review.archive.origin.entryID, pages: review.pages)
    }

    var route: OrganizationRoute { .init(bookID: bookID, pages: pages, entryID: entryID) }
}

struct OutputViewState: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable { case guided, free }
    enum Input: String, Codable, Sendable { case ink, text }

    var mode: Mode = .guided
    var input: Input = .ink
    var ratio = 0.45
    var paperY: CGFloat = 0
    var textY: CGFloat = 0
    var cardID: UUID?
    var mapCenter: CGPoint?
    var mapScale: CGFloat?
    var color = InkColor.blue
    var erasing = false
}

struct OutputBoard: Codable, Equatable, Sendable {
    var ink: [UUID] = []
    var text = ""
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmpty: Bool { ink.isEmpty && trimmed.isEmpty }

    // 仅在判断有无新增表达时忽略首尾留白，保存和回放仍保留原始排版。
    func expressesChange(from initial: Self) -> Bool {
        !isEmpty && (ink != initial.ink || trimmed != initial.trimmed)
    }
}

/// 只记录明确查看资料的位置与版本，不把参考答案写进讲解。
struct OutputHint: Codable, Equatable, Sendable {
    let cardID: UUID?
    let version: String
    // 单卡与早期整章记录没有版次。旧章提示保留时点，不能核实为最新版。
    var previous: Bool?
    var time = 0
}

struct OutputClip: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case audio, screen, silentScreen
        var fileExtension: String { self == .audio ? "m4a" : "mp4" }
        var label: String {
            switch self {
            case .audio: "录音"
            case .screen: "录屏并录音"
            case .silentScreen: "仅录画面"
            }
        }
    }
    var id = UUID()
    let kind: Kind
    let start: Int
    let duration: Int
    var interrupted = false

    var end: Int { start.addingReportingOverflow(duration).overflow ? Int.max : start + duration }
    var fileName: String { id.uuidString + "." + kind.fileExtension }
}

struct OutputStep: Codable, Equatable, Sendable {
    enum Change: Codable, Equatable, Sendable {
        case text(String)
        case strokes(index: Int, removed: Int, inserted: [UUID])
    }

    let time: Int
    let change: Change

    @discardableResult
    func apply(to board: inout OutputBoard) -> Bool {
        switch change {
        case .text(let value):
            board.text = value
        case .strokes(let index, let removed, let inserted):
            guard index >= 0, index <= board.ink.count, removed >= 0, removed <= board.ink.count - index
            else { return false }
            board.ink.replaceSubrange(index..<(index + removed), with: inserted)
        }
        return true
    }
}

struct OutputTake: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var parentID: UUID?
    var view = OutputViewState()
    var board = OutputBoard()
    var steps: [OutputStep] = []
    var hints: [OutputHint] = []
    var clips: [OutputClip] = []
    var gaps: [Int] = []
    var updatedAt = Date()
    var finishedAt: Date?
    var duration = 0

    var preview: String {
        let text = board.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !text.isEmpty { return String(text.prefix(60)) }
        if !board.ink.isEmpty { return "手写 \(board.ink.count) 笔" }
        return clips.first?.kind.label ?? "讲解"
    }
}

struct OutputArchive: Codable, Equatable, Sendable {
    let scope: OutputScope
    var revision: UUID?
    var completed: [OutputTake] = []
    var draft: OutputTake?
    /// 每个真实笔画只存一份 PencilKit 原始数据。历史、补充与撤销共用不可变笔画。
    var ink: [UUID: Data] = [:]

    func initialBoard(for take: OutputTake) -> OutputBoard {
        guard let parent = take.parentID else { return .init() }
        return completed.first { $0.id == parent }?.board ?? .init()
    }

    func board(for take: OutputTake, at time: Int) -> OutputBoard {
        if time >= take.duration { return take.board }
        var result = initialBoard(for: take)
        for step in take.steps {
            if step.time > time { break }
            step.apply(to: &result)
        }
        return result
    }

    var takes: [OutputTake] { completed + (draft.map { [$0] } ?? []) }

    mutating func removeUnusedInk() {
        var used = Set<UUID>()
        for take in takes {
            used.formUnion(take.board.ink)
            for step in take.steps {
                if case .strokes(_, _, let ids) = step.change { used.formUnion(ids) }
            }
        }
        ink = ink.filter { used.contains($0.key) }
    }
}

/// 临时工作面可以为空。只有读者的表达与起始稿不同，才投影成可恢复草稿。
struct OutputEditor {
    enum Start { case supplement, retell }
    private var document: OutputArchive
    private var take: OutputTake
    private var origin: OutputBoard
    private var index = OutputInkIndex()
    private(set) var reviewing: OutputTake?

    init(archive: OutputArchive) {
        document = archive
        let current = archive.draft ?? OutputTake()
        take = current
        origin = archive.initialBoard(for: current)
        if archive.draft == nil { reviewing = archive.completed.last }
        document.draft = nil
    }

    var view: OutputViewState {
        get { take.view }
        set { take.view = newValue }
    }
    var board: OutputBoard { take.board }
    var current: OutputTake { take }
    var elapsed: Int { take.duration }
    var hasExpression: Bool {
        !take.clips.isEmpty || take.board.expressesChange(from: origin)
    }
    var archive: OutputArchive {
        var result = document
        if hasExpression { result.draft = take }
        else if !result.ink.isEmpty { result.removeUnusedInk() }
        return result
    }

    mutating func persisted(_ revision: UUID?) { document.revision = revision }

    mutating func begin(_ start: Start) {
        guard !hasExpression else { return }
        document.removeUnusedInk()
        index = .init()
        let last = document.completed.last
        take = OutputTake()
        if start == .supplement, let last {
            take.parentID = last.id
            take.board = last.board
            take.view = last.view
        }
        origin = take.board
        reviewing = nil
    }

    mutating func reference(_ hint: OutputHint, at time: Int) {
        guard reviewing == nil else { return }
        var current = hint
        current.time = max(0, time)
        take.hints.append(current)
        take.duration = max(take.duration, current.time)
    }

    mutating func type(_ text: String, at time: Int) {
        guard reviewing == nil, take.board.text != text else { return }
        record(.text(text), at: time)
    }

    mutating func setInk(_ ids: [UUID], at time: Int) {
        let old = take.board.ink
        guard ids != old else { return }
        let start = zip(ids, old).prefix(while: ==).count
        let tail = zip(ids.dropFirst(start).reversed(), old.dropFirst(start).reversed()).prefix(while: ==).count
        record(.strokes(index: start, removed: old.count - start - tail,
                        inserted: Array(ids[start..<(ids.count - tail)])), at: time)
    }

    private mutating func record(_ change: OutputStep.Change, at time: Int) {
        let step = OutputStep(time: max(time, take.steps.last?.time ?? 0), change: change)
        guard step.apply(to: &take.board) else { return }
        take.steps.append(step)
        take.duration = max(take.duration, step.time)
        take.updatedAt = .now
    }

    mutating func append(_ clip: OutputClip) {
        guard reviewing == nil, clip.duration > 0, clip.start >= (take.clips.last?.end ?? 0),
              clip.end < Int.max, !take.clips.contains(where: { $0.id == clip.id }) else { return }
        take.clips.append(clip)
        take.duration = max(take.duration, clip.end)
        take.updatedAt = .now
    }

    mutating func markGap(at time: Int) {
        guard reviewing == nil else { return }
        take.gaps.append(max(0, time))
        take.duration = max(time, take.duration)
    }

    @discardableResult
    mutating func finish(at time: Int) -> OutputTake? {
        guard reviewing == nil, hasExpression else { return nil }
        take.duration = max(take.duration, time, take.hints.last?.time ?? 0)
        take.finishedAt = .now
        let saved = take
        document.completed.append(saved)
        discard()
        return saved
    }

    mutating func discard() {
        document.removeUnusedInk()
        index = .init()
        take = .init()
        origin = .init()
        reviewing = document.completed.last
    }

    mutating func draw(_ drawing: PKDrawing, at time: Int) {
        guard reviewing == nil else { return }
        let ids = index.identifiers(for: drawing, existing: take.board.ink, data: &document.ink)
        setInk(ids, at: time)
    }
}
