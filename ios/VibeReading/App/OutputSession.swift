import SwiftUI
import PencilKit

@MainActor @Observable
final class OutputSession {
    let library: BookLibrary
    let scope: OutputScope
    let draft: OutputDraft
    let recorder: OutputRecorder
    private(set) var surface: OutputSurface
    private(set) var guide: OutputGuide
    private(set) var legacy: Bool
    private(set) var busy = false
    var notice: String?
    private var epoch: TimeInterval
    private var suspended = false
    private var returning = false

    init(library: BookLibrary, archive: OutputArchive, guide: OutputGuide, legacy: Bool) throws {
        self.library = library
        self.scope = archive.scope
        self.guide = guide
        self.legacy = legacy
        let draft = OutputDraft(archive: archive) { try await library.saveOutput($0) }
        self.draft = draft
        recorder = OutputRecorder(library: library, scope: archive.scope)
        epoch = ProcessInfo.processInfo.systemUptime - Double(draft.editor.elapsed) / 1000
        surface = try Self.surface(draft, guide: guide, fresh: archive.draft == nil)
        connect()
        recorder.time = { [weak self] in self?.time ?? 0 }
        recorder.receive = { [weak self] clip, start in
            guard let self else { return }
            self.draft.edit { editor in
                if let clip { editor.append(clip) }
                if clip?.interrupted != false { editor.markGap(at: clip?.end ?? start) }
            }
            Task { @MainActor in await self.draft.flush() }
        }
    }

    private static func surface(_ draft: OutputDraft, guide: OutputGuide, fresh: Bool) throws -> OutputSurface {
        var view = draft.editor.view
        let selected = fresh ? guide.first : guide.restored(view.cardID)
        if selected != view.cardID { view.mapCenter = nil; view.mapScale = nil }
        view.cardID = selected
        let board = draft.editor.board
        let drawing = try draft.archive.drawing(for: board)
        return OutputSurface(view: view, drawing: drawing, typed: board.text)
    }

    private func connect() {
        let draft = self.draft
        draft.edit { $0.view = surface.view }
        surface.onView = { [weak draft] view in draft?.edit { $0.view = view } }
        surface.onDraw = { [weak self] drawing in
            guard let self else { return }
            let now = self.time
            self.draft.edit { $0.draw(drawing, at: now) }
        }
        surface.onType = { [weak self] text in
            guard let self else { return }
            let now = self.time
            self.draft.edit { $0.type(text, at: now) }
        }
    }

    var time: Int {
        let elapsed = (ProcessInfo.processInfo.systemUptime - epoch) * 1000
        return max(0, draft.editor.elapsed, Int(elapsed))
    }
    var canFinish: Bool {
        draft.reviewing == nil && (draft.editor.hasExpression || recorder.state.running) &&
            recorder.state.pending == nil && !busy && !draft.finalizing
    }
    var opening: String? {
        guard !draft.editor.hasExpression, !recorder.state.running, draft.editor.current.parentID == nil,
              surface.view.mode == .guided else { return nil }
        return guide.opening(surface.view.cardID)
    }

    func replaceGuide(_ updated: OutputGuide, legacy: Bool) {
        guide = updated
        self.legacy = legacy
        if let old = surface.view.cardID, guide.restored(old) == nil {
            surface.view.cardID = nil
            surface.view.mapCenter = nil
            surface.view.mapScale = nil
        }
    }

    func reference(_ hint: OutputHint) {
        let now = time
        draft.edit { $0.reference(hint, at: now) }
    }

    func begin(_ start: OutputEditor.Start) {
        guard !busy, !legacy, draft.reviewing != nil else { return }
        draft.begin(start)
        resetPaper(fresh: start == .retell)
    }

    private func resetPaper(fresh: Bool) {
        do {
            surface = try Self.surface(draft, guide: guide, fresh: fresh)
            epoch = ProcessInfo.processInfo.systemUptime
            connect()
        } catch { notice = "无法恢复原笔迹，已保留之前的讲解。" }
    }

    enum Action { case leave, finish, discard, background }

    @discardableResult
    func commit(_ action: Action) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        let closing = Task { await recorder.stop(interrupted: action == .background) }
        if draft.reviewing == nil { await surface.settle() }
        await closing.value
        switch action {
        case .leave, .background: return await draft.flush()
        case .finish:
            guard draft.editor.hasExpression else {
                notice = "还没有可保存的讲解。写一点或再录一段就能完成。"
                return false
            }
            return await draft.finish(at: time)
        case .discard:
            guard await draft.discard() else { return false }
            resetPaper(fresh: true)
            return true
        }
    }

    func background() {
        guard !suspended else { return }
        suspended = true
        let task = UIApplication.shared.beginBackgroundTask(withName: "保存本章讲解", expirationHandler: nil)
        Task {
            if busy { await recorder.stop(interrupted: true) }
            else { await commit(.background) }
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
            if returning { resume() }
        }
    }

    func resume() {
        guard suspended else { return }
        if busy { returning = true; return }
        returning = false
        suspended = false
        epoch = ProcessInfo.processInfo.systemUptime - Double(draft.editor.elapsed) / 1000
    }
}
