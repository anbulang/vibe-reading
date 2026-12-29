import Foundation
import Observation

/// 保存的是某一代快照。旧请求只交回磁盘版本号，不能把仍在输入的编辑器换回旧版。
@MainActor @Observable
final class OutputDraft {
    enum Status { case empty, pending, saved, failed }
    private(set) var status: Status
    private(set) var editor: OutputEditor
    private(set) var finalizing = false
    private enum Retry { case finish(Int), discard }
    private var failedAction: Retry?
    var retryingDiscard: Bool {
        if case .discard = failedAction { return true }
        return false
    }
    var retryTitle: String {
        switch failedAction {
        case .finish: "重试完成"
        case .discard: "重试放弃"
        case nil: "重试保存"
        }
    }
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var persisted = 0
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var flight: Task<Bool, Never>?
    private let write: @MainActor (OutputArchive) async throws -> OutputArchive

    @ObservationIgnored private var cleanup: (@MainActor (OutputTake, OutputArchive) async -> Void)?

    convenience init(archive: OutputArchive, library: BookLibrary) {
        self.init(archive: archive) { try await library.saveOutput($0) }
        cleanup = { take, saved in await library.releaseDiscardedOutput(take, after: saved) }
    }


    init(archive: OutputArchive, write: @escaping @MainActor (OutputArchive) async throws -> OutputArchive) {
        editor = OutputEditor(archive: archive)
        status = archive.draft == nil ? .empty : .saved
        self.write = write
    }

    /// 上次保存的板书不能代表正在录制或收尾的媒体也已落盘。
    func saveLabel(writing: Bool, recording: OutputRecording) -> String? {
        guard !writing, recording.idle else { return nil }
        switch status {
        case .saved: return "已保存"
        case .pending: return "保存中…"
        case .empty, .failed: return nil
        }
    }

    var reviewing: OutputTake? { editor.reviewing }
    var archive: OutputArchive { editor.archive }

    @discardableResult
    func begin(_ start: OutputEditor.Start) -> Bool {
        guard !finalizing, generation == persisted, let prior = reviewing else { return false }
        // 先检查能否重建纸面，失败时仍留在可回看的历史版本。
        if start == .supplement, (try? archive.drawing(for: prior.board)) == nil { return false }
        editor.begin(start)
        status = .empty
        return true
    }

    func edit(_ change: (inout OutputEditor) -> Void) {
        guard !finalizing, reviewing == nil else { return }
        let mattered = editor.hasExpression
        let count = editor.current.steps.count
        let hints = editor.current.hints.count
        let clips = editor.current.clips.count
        let gaps = editor.current.gaps.count
        let prior = editor.view
        change(&editor)
        guard mattered || editor.hasExpression else { return }
        guard count != editor.current.steps.count || prior != editor.view || hints != editor.current.hints.count ||
                clips != editor.current.clips.count || gaps != editor.current.gaps.count else { return }
        failedAction = nil
        generation += 1
        status = .pending
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            _ = await self?.flush()
        }
    }

    @discardableResult
    func flush() async -> Bool {
        debounce?.cancel()
        debounce = nil
        while generation != persisted || flight != nil {
            if finalizing && retryingDiscard { return false }
            if let existing = flight {
                if !(await existing.value) { return false }
                continue
            }
            let revision = generation
            let snapshot = editor.archive
            let saving = Task {
                defer { flight = nil }
                do {
                    let saved = try await write(snapshot)
                    editor.persisted(saved.revision)
                    persisted = revision
                    if revision == generation { status = saved.draft == nil ? .empty : .saved }
                    return true
                } catch {
                    status = .failed
                    return false
                }
            }
            flight = saving
            if !(await saving.value) { return false }
        }
        return true
    }

    func finish(at time: Int) async -> Bool { await close(at: time) }
    func discard() async -> Bool { await close(at: nil) }

    func retry() async -> Bool {
        switch failedAction {
        case .finish(let time): await finish(at: time)
        case .discard: await discard()
        case nil: await flush()
        }
    }

    private func close(at time: Int?) async -> Bool {
        guard !finalizing, reviewing == nil else { return false }
        finalizing = true
        defer { finalizing = false }
        failedAction = time.map(Retry.finish) ?? .discard
        if time != nil {
            guard await flush() else { return false }
        } else {
            // 等已在写的版本交回修订号。用户明确放弃的改动无须先保存成功。
            debounce?.cancel()
            debounce = nil
            _ = await flight?.value
        }
        var proposal = editor
        if let time {
            guard proposal.finish(at: time) != nil else { return false }
        } else { proposal.discard() }
        do {
            status = .pending
            let saved = try await write(proposal.archive)
            if time == nil { await cleanup?(editor.current, saved) }
            editor = OutputEditor(archive: saved)
            persisted = generation
            failedAction = nil
            status = .empty
            return true
        } catch {
            // 失败时保留编辑器原件，重试或继续输入都以旧磁盘版本为准。
            status = .failed
            return false
        }
    }
}

extension OutputArchive {
    func lineage(of take: OutputTake) -> [OutputTake] {
        var result = [take]
        var parent = take.parentID
        var visited: Set<UUID> = [take.id]
        while let id = parent, visited.insert(id).inserted,
              let inherited = completed.last(where: { $0.id == id }) {
            result.append(inherited)
            parent = inherited.parentID
        }
        return result.reversed()
    }
}
