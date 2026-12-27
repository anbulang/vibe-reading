import SwiftUI

struct OutputWorkspace: View {
    let session: OutputSession
    let generation: UUID
    let materials: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var narrowMap = false
    @State private var history = false
    @State private var discard = false
    @State private var originalRatio: CGFloat?

    private var draft: OutputDraft { session.draft }
    private var recorder: OutputRecorder { session.recorder }
    private var guided: Bool { session.surface.view.mode == .guided }
    private var reviewing: Bool { draft.reviewing != nil }
    private var reviewingOrIdle: Bool { reviewing || recorder.state.idle }

    var body: some View {
        VStack(spacing: 0) {
            heading
            if !recorder.state.idle { OutputRecordingControls(session: session) }
            if draft.status == .failed {
                HStack {
                    Label("暂未保存，请检查本机空间后重试。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).lineLimit(2)
                    Spacer()
                    Button(draft.retryTitle) { Task { await session.retry() } }
                        .frame(minHeight: 44).disabled(!recorder.state.idle).accessibilityIdentifier("output.retry")
                }.font(.subheadline).padding(.horizontal)
            }
            if let message = session.inkNotice {
                Text(message).font(.subheadline).padding(.horizontal).accessibilityIdentifier("output.pendingInk")
            }
            if let note = session.notice ?? recorder.notice {
                HStack {
                    Text(note).font(.subheadline)
                    Spacer()
                    Button("收起", systemImage: "xmark") { session.notice = nil; recorder.notice = nil }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }.padding(.horizontal).background(.orange.opacity(0.08))
            }
            Divider()
            if let take = draft.reviewing {
                OutputPlayback(archive: draft.archive, take: take, session: session, covered: history).id(take.id)
            } else { editor }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if reviewing {
                    Button("历次讲解", systemImage: "clock.arrow.circlepath") { history = true }
                        .accessibilityIdentifier("output.history")
                } else if recorder.state.idle {
                    Button("录音", systemImage: "mic") { start(.audio) }
                        .accessibilityIdentifier("output.audio")
                }
                if !reviewing || !session.legacy {
                    Menu { options } label: {
                        Label("更多", systemImage: "ellipsis.circle")
                    }.accessibilityIdentifier("output.more")
                }
                if reviewing {
                    if !session.legacy {
                        Button("再讲一点") { session.begin(.supplement) }
                            .buttonStyle(.borderedProminent).accessibilityIdentifier("output.supplement")
                    }
                } else {
                    Button("完成讲解") { Task { await session.commit(.finish) } }
                        .buttonStyle(.borderedProminent).disabled(!session.canFinish)
                        .accessibilityIdentifier("output.finish")
                }
            }
        }
        .sheet(isPresented: $history) { OutputHistory(session: session) }
        .alert("放弃本次草稿？", isPresented: $discard) {
            Button("放弃草稿", role: .destructive) { Task { await session.commit(.discard) } }
            Button("取消", role: .cancel) {}
        } message: { Text("只清除本次新增的书写、文字和录制片段。以前完成的讲解仍保留。") }
        .onChange(of: draft.editor.current.id) {
            if session.legacy && draft.reviewing == nil && !draft.editor.hasExpression { dismiss() }
        }
        .disabled(session.busy || draft.finalizing)
    }

    private var heading: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.guide.map.title).font(.headline).lineLimit(1)
                if session.legacy {
                    Text("旧目录 · \(Chapter(title: "", pages: session.scope.pages).pageLabel)")
                        .font(.caption).foregroundStyle(.orange)
                } else if let take = draft.reviewing {
                    Text(take.finishedAt ?? take.updatedAt, format: .dateTime.month().day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if !reviewing {
                if !session.surface.writing && (draft.status == .saved || draft.status == .pending) {
                    Text(draft.status == .saved ? "已保存" : "保存中…").font(.caption)
                        .foregroundStyle(.secondary).accessibilityIdentifier("output.save")
                }
                Button {
                    session.surface.view.mode = guided ? .free : .guided
                    narrowMap = false
                } label: {
                    Label(guided ? "自由讲解" : "引导讲解",
                          systemImage: guided ? "arrow.up.left.and.arrow.down.right" : "point.3.connected.trianglepath.dotted")
                        .font(.subheadline.weight(.medium)).lineLimit(1)
                }.accessibilityIdentifier("output.mode")
                    .accessibilityValue(guided ? "当前引导讲解" : "当前自由讲解")
                    .disabled(session.surface.writing)
            } else {
                Button("查看材料", action: materials).accessibilityIdentifier("output.materials")
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 48)
    }

    @ViewBuilder private var options: some View {
        if !reviewing && recorder.state.idle {
            Section("仅录本应用画面，可能包含展开的材料。录制保存在本机。") {
                Button("录屏并录音", systemImage: "record.circle") { start(.screen) }
                    .accessibilityIdentifier("output.screen")
            }
        }
        if !reviewing {
            Button("查看材料", systemImage: "rectangle.stack", action: materials)
            if !draft.archive.takes.isEmpty && reviewingOrIdle {
                Button("历次讲解", systemImage: "clock.arrow.circlepath") {
                    Task {
                        guard await session.commit(.leave) else { return }
                        history = true
                    }
                }.accessibilityIdentifier("output.history")
            }
        }
        if reviewing && !session.legacy {
            Button("从头讲一遍", systemImage: "arrow.counterclockwise") { session.begin(.retell) }
                .accessibilityIdentifier("output.retell")
        } else if !reviewing && (draft.editor.hasExpression || !recorder.state.idle ||
                                 draft.status == .failed || session.inkNotice != nil) {
            Button("放弃本次草稿", systemImage: "trash", role: .destructive) { discard = true }
                .accessibilityIdentifier("output.discard")
        }
    }

    private func start(_ input: OutputRecording.Input) {
        Task { await recorder.start(input) }
    }

    private var editor: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let layout = OutputLayout(width: width, ratio: session.surface.view.ratio)
            let left = guided ? layout.left : 0
            let compact = guided && layout.left == 0
            HStack(spacing: 0) {
                if left > 0 {
                    clues.frame(width: left)
                }
                OutputBoardView(surface: session.surface, prompt: session.opening,
                                showClues: compact ? { narrowMap = true } : nil)
                    .frame(width: max(1, width - left))
                    .id(draft.editor.current.id)
            }
            .overlay(alignment: .leading) {
                if left > 0 { divider(width: width, left: left).offset(x: left - 12) }
            }
            .sheet(isPresented: $narrowMap) {
                NavigationStack {
                    clues
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("收起") { narrowMap = false } }
                }
            }
            .onChange(of: compact) { if !compact { narrowMap = false } }
        }
    }

    private var clues: some View {
        @Bindable var surface = session.surface
        @Bindable var lesson = session
        return OutputGuideView(guide: session.guide, generation: generation, view: $surface.view,
                               temporary: $lesson.folds.temporary, materials: {
            narrowMap = false
            materials()
        }, reference: session.reference)
    }

    private func divider(width: CGFloat, left: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color(uiColor: .separator)).frame(width: 1)
            Capsule().fill(.secondary.opacity(0.55)).frame(width: 5, height: 42)
        }
        .frame(width: 24).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { drag in
                if originalRatio == nil { originalRatio = left / width }
                adjust((originalRatio ?? 0.45) + drag.translation.width / width, width: width)
            }.onEnded { _ in originalRatio = nil })
        .accessibilityElement().accessibilityLabel("调整脑图和写字板宽度")
        .accessibilityValue("脑图 \(Int(left / width * 100))%")
        .accessibilityAdjustableAction { direction in
            adjust(left / width + (direction == .increment ? 0.05 : -0.05), width: width)
        }.accessibilityIdentifier("output.divider")
    }

    private func adjust(_ ratio: CGFloat, width: CGFloat) {
        guard !session.surface.writing, width > 0 else { return }
        session.surface.view.ratio = OutputLayout(width: width, ratio: ratio).left / width
    }
}

struct OutputRecordingControls: View {
    let session: OutputSession
    private var recorder: OutputRecorder { session.recorder }

    var body: some View {
        let state = recorder.state
        HStack(spacing: 10) {
            if recorder.cancelling {
                ProgressView("正在取消录屏…").controlSize(.small)
            } else if state.pending != nil {
                ProgressView().controlSize(.small)
                Text("等待系统确认…")
                Spacer()
                Button("取消") { Task { await recorder.stop() } }.frame(minHeight: 44)
            } else if state.running || state.paused != nil {
                Circle().fill(state.running ? .red : .secondary).frame(width: 9, height: 9)
                Text(state.active?.kind.label ?? "已暂停").font(.callout)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text(OutputClip.timestamp(state.recorded(at: session.time))).font(.callout.monospacedDigit())
                }
                Spacer(minLength: 0)
                Button(state.running ? "暂停" : "继续", systemImage: state.running ? "pause.fill" : "play.fill") {
                    Task {
                        if let input = state.paused { await recorder.start(input) }
                        else { await recorder.stop(pause: true) }
                    }
                }.labelStyle(.iconOnly).frame(width: 44, height: 44).accessibilityIdentifier("output.pause")
                Button("停止", systemImage: "stop.fill") { Task { await recorder.stop() } }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44).accessibilityIdentifier("output.stop")
            } else {
                ProgressView("正在保存录制…").controlSize(.small)
            }
        }
        .padding(.horizontal).frame(minHeight: 44).background(.red.opacity(0.05))
    }
}
