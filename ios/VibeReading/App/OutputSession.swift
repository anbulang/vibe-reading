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
    var folds: OutputGuide.Folds
    private(set) var legacy: Bool
    var busy: Bool { lifecycle.busy }
    var notice: String?
    private let lifecycle: OutputSessionLifecycle
    private var awaitingLastStroke = false
    var inkNotice: String? {
        awaitingLastStroke && surface.writing ? "正在接收最后的笔迹，请稍后重试。" : nil
    }

    init(library: BookLibrary, archive: OutputArchive, guide: OutputGuide, legacy: Bool) throws {
        self.library = library
        self.scope = archive.scope
        self.guide = guide
        self.legacy = legacy
        let draft = OutputDraft(archive: archive, library: library)
        self.draft = draft
        recorder = OutputRecorder(library: library, scope: archive.scope)
        lifecycle = OutputSessionLifecycle(draft: draft)
        let initial = try Self.surface(draft, guide: guide, fresh: archive.draft == nil)
        surface = initial
        folds = .init(guide, selected: initial.view.cardID)
        connect()
        recorder.time = { [weak self] in self?.lifecycle.startTimeline() ?? 0 }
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
            let now = drawing.strokes.isEmpty ? self.time : self.lifecycle.startTimeline()
            self.draft.edit { $0.draw(drawing, at: now) }
        }
        surface.onType = { [weak self] text in
            guard let self else { return }
            guard text != self.draft.editor.board.text else { return }
            let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let now = blank ? self.time : self.lifecycle.startTimeline()
            self.draft.edit { $0.type(text, at: now) }
        }
    }

    var time: Int { lifecycle.time() }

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
        folds.refresh(updated)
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
        guard draft.begin(start) else {
            notice = "无法恢复原稿，请先核对上一次讲解。"
            return
        }
        resetPaper(fresh: start == .retell)
    }

    private func resetPaper(fresh: Bool) {
        do {
            surface = try Self.surface(draft, guide: guide, fresh: fresh)
            folds = .init(guide, selected: surface.view.cardID)
            lifecycle.resetClock()
            connect()
        } catch { notice = "无法恢复原笔迹，已保留之前的讲解。" }
    }

    func retry() async {
        guard recorder.state.idle else { return }
        await lifecycle.perform { [self] in
            let id = draft.editor.current.id
            if !draft.retryingDiscard {
                awaitingLastStroke = !(await surface.settle())
                guard !awaitingLastStroke else { return false }
            }
            guard await draft.retry() else { return false }
            if id != draft.editor.current.id, draft.reviewing == nil { resetPaper(fresh: true) }
            return true
        }
    }

    enum Action { case leave, finish, discard, background }

    @discardableResult
    func commit(_ action: Action) async -> Bool {
        await lifecycle.perform { [self] in await save(action) }
    }

    private func save(_ action: Action) async -> Bool {
        let closing = Task { await recorder.stop(interrupted: action == .background) }
        if draft.reviewing == nil, action != .discard {
            _ = await surface.settle()
        }
        await closing.value
        awaitingLastStroke = draft.reviewing == nil && surface.writing && action != .discard
        if awaitingLastStroke {
            // 超时只保存已经收到的部分，不销毁画布或把讲解定稿。
            await draft.flush()
            return false
        }
        switch action {
        case .leave: return await lifecycle.leave()
        case .background: return await draft.flush()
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
        guard let closing = lifecycle.background({ [self] saving in
            if saving { await recorder.stop(interrupted: true) }
            else { _ = await save(.background) }
        }) else { return }
        let task = OutputBackgroundTime("保存本章讲解")
        Task {
            await closing.value
            task.end()
        }
    }

    func resume() { lifecycle.resume() }
}
