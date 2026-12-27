import AVFoundation
import PencilKit
import SwiftUI

struct OutputHistory: View {
    let session: OutputSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let archive = session.draft.archive
        NavigationStack {
            List {
                ForEach(archive.takes.reversed()) { take in
                    NavigationLink {
                        OutputPlayback(archive: archive, take: take, session: session)
                            .navigationTitle(title(take))
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(title(take)).font(.headline)
                            Text(take.preview).lineLimit(2)
                            Text(take.finishedAt ?? take.updatedAt, format: .dateTime.year().month().day().hour().minute())
                                .foregroundStyle(.secondary).font(.caption)
                        }.padding(.vertical, 5)
                    }.accessibilityIdentifier("output.history.take")
                }
            }
            .navigationTitle("历次讲解").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }

    private func title(_ take: OutputTake) -> String {
        if take.finishedAt == nil { return "本次草稿" }
        return take.parentID == nil ? "独立讲解" : "补充讲解"
    }
}

struct OutputPlayback: View {
    let archive: OutputArchive
    let take: OutputTake
    let session: OutputSession
    var covered = false
    @State private var previous: OutputTake?

    var body: some View {
        let current = previous ?? take
        VStack(spacing: 0) {
            if take.parentID != nil {
                Menu {
                    ForEach(archive.lineage(of: take).reversed()) { part in
                        Button {
                            previous = part
                        } label: {
                            Text(part.id == take.id ? "本次补充" : "原稿 · \((part.finishedAt ?? part.updatedAt).formatted())")
                        }
                    }
                } label: {
                    Label(current.id == take.id ? "本次补充 · 查看原稿与原声" : "正在回看原稿 · 返回补充",
                          systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.subheadline).frame(minHeight: 44)
                }
            }
            OutputTimeline(archive: archive, take: current, session: session, covered: covered).id(current.id)
        }
    }
}

private struct OutputTimeline: View {
    let archive: OutputArchive
    let take: OutputTake
    let session: OutputSession
    let covered: Bool
    @Environment(\.scenePhase) private var phase
    @State private var tick = Int.max
    @State private var clip: OutputClip?
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var loading = false
    @State private var missing = false
    @State private var showReferences = false
    @State private var seeking = false

    private var duration: Int { clip?.duration ?? take.duration }
    private var position: Int { min(duration, tick) }
    private var moment: Int { (clip?.start ?? 0) + position }
    private var video: Bool { clip.map { $0.kind != .audio } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            tools
            Divider()
            if loading { ProgressView("准备播放…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                if missing { Text("片段暂时无法播放，仍可回看当时的板书。").font(.footnote).foregroundStyle(.orange) }
                if video, let player, !missing {
                    OutputVideo(player: player).background(.black)
                } else {
                    let board = archive.board(for: take, at: moment)
                    OutputReplayBoard(archive: archive, board: board)
                }
            }
            Divider()
            HStack {
                Button {
                    if playing { pause() } else { play() }
                } label: {
                    Label(playing ? "暂停播放" : "播放", systemImage: playing ? "pause.fill" : "play.fill")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                .disabled(duration == 0 || loading)
                .accessibilityIdentifier("output.play")
                Text(OutputClip.timestamp(position))
                Slider(value: Binding(get: { Double(position) }, set: { tick = Int($0) }),
                       in: 0...Double(max(1, duration)), onEditingChanged: { editing in
                    seeking = editing
                    if editing { pause() } else { seek(position) }
                })
                .accessibilityLabel("回放位置").disabled(loading || duration == 0)
                Text(OutputClip.timestamp(duration))
            }
            .font(.callout.monospacedDigit()).padding(.horizontal).frame(minHeight: 56)
        }
        .task(id: clip?.id) { await load() }
        .task(id: playing) { if playing { await follow() } }
        .onChange(of: covered) { if covered { pause() } }
        .onChange(of: phase) { if phase != .active { pause() } }
        .onDisappear { pause() }
    }

    private var tools: some View {
        HStack {
            if take.clips.isEmpty {
                Label("板书回放", systemImage: "pencil.line").font(.headline)
            } else {
                Menu {
                    Button("全部板书") { select(nil) }
                    ForEach(Array(take.clips.enumerated()), id: \.element.id) { index, item in
                        Button("\(index + 1) · \(item.kind.label) · \(OutputClip.timestamp(item.duration))\(item.interrupted ? " · 中断" : "")") {
                            select(item)
                        }
                    }
                } label: {
                    Label((clip?.kind.label ?? "全部板书") + " · \(take.clips.count) 段",
                          systemImage: "waveform.circle")
                }.accessibilityIdentifier("output.clips")
            }
            Spacer()
            if !take.hints.isEmpty || !take.gaps.isEmpty {
                Button(take.gaps.isEmpty ? "看过的提示" : "提示与中断", systemImage: "clock.arrow.circlepath") {
                    pause()
                    showReferences = true
                }
                .popover(isPresented: $showReferences) { references }
            }
        }
        .padding(.horizontal).frame(minHeight: 48)
    }

    private var references: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(take.hints.indices, id: \.self) { index in
                    let hint = take.hints[index]
                    let valid = session.guide.matches(hint)
                    let source = hint.cardID.flatMap { session.guide.map[$0] }
                    let label = source.map { session.guide.review.position($0) } ?? "章节材料"
                    Button {
                        select(nil)
                        tick = hint.time
                        showReferences = false
                    } label: {
                        Label("\(OutputClip.timestamp(hint.time)) · \(valid ? label : "出处已变化或已删除")",
                              systemImage: "lightbulb")
                            .multilineTextAlignment(.leading).frame(minHeight: 44)
                    }
                }
                ForEach(take.gaps.indices, id: \.self) { index in
                    Label("\(OutputClip.timestamp(take.gaps[index])) · 录制中断",
                          systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
            }.padding()
        }
        .frame(idealWidth: 360, idealHeight: 300)
    }

    private func select(_ item: OutputClip?) {
        pause()
        guard clip != item else { seek(0); return }
        player = nil
        missing = false
        tick = 0
        loading = item != nil
        clip = item
    }

    private func load() async {
        guard let item = clip else { return }
        do {
            let url = try await session.library.outputMediaURL(for: archive.scope, clip: item)
            let asset = AVURLAsset(url: url)
            guard try await asset.load(.isPlayable) else { throw OutputStoreError.missingClip }
            guard !Task.isCancelled, clip == item else { return }
            let audio = AVAudioSession.sharedInstance()
            try? audio.setCategory(.playback, mode: .default)
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            loading = false
            play()
        } catch {
            guard !Task.isCancelled, clip == item else { return }
            missing = true
            loading = false
        }
    }

    private func play() {
        guard !covered, phase == .active else { return }
        if position >= duration { seek(0) }
        playing = true
        player?.play()
    }

    private func pause() {
        player?.pause()
        playing = false
    }

    private func seek(_ time: Int) {
        tick = min(max(0, time), duration)
        player?.seek(to: CMTime(value: Int64(tick), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// 有媒体时钟时只跟随实际播放头，缓冲或拖动进度条不让板书抢跑。
    private func follow() async {
        let start = ProcessInfo.processInfo.systemUptime
        let initial = position
        while !Task.isCancelled && playing && !seeking {
            if let player {
                if player.currentItem?.status == .failed {
                    pause()
                    self.player = nil
                    missing = true
                    return
                }
                let elapsed = player.currentTime().seconds
                if elapsed.isFinite { tick = max(0, Int((elapsed * 1000).rounded())) }
            } else { tick = initial + Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
            if tick >= duration { pause(); return }
            try? await Task.sleep(for: .milliseconds(80))
        }
    }
}

private struct OutputVideo: UIViewRepresentable {
    let player: AVPlayer
    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> PlayerView { PlayerView() }
    func updateUIView(_ view: PlayerView, context: Context) { (view.layer as? AVPlayerLayer)?.player = player }
}

private struct OutputReplayBoard: View {
    let archive: OutputArchive
    let board: OutputBoard
    var body: some View {
        VStack(spacing: 0) {
            if !board.ink.isEmpty { OutputInkReplay(archive: archive, board: board) }
            if !board.text.isEmpty {
                ScrollView {
                    Text(board.text).font(.title3).lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(22).textSelection(.enabled)
                }
                .frame(maxHeight: board.ink.isEmpty ? .infinity : 180)
            }
            if board.isEmpty {
                ContentUnavailableView("此刻没有板书", systemImage: "waveform",
                    description: Text("可从上方选择录制片段，或拖动下方时间线。"))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct OutputInkReplay: View {
    let archive: OutputArchive
    let board: OutputBoard
    @State private var drawing: PKDrawing?
    @State private var failed = false

    var body: some View {
        GeometryReader { proxy in
            if let drawing {
                ReplayCanvas(drawing: drawing, size: proxy.size)
            } else if failed {
                Text("这部分原笔迹暂时无法读取。").foregroundStyle(.secondary).padding()
            }
        }
        .task(id: board.ink) {
            let snapshot = board
            let value = await Task.detached(priority: .userInitiated) { try? archive.drawing(for: snapshot) }.value
            guard !Task.isCancelled else { return }
            drawing = value
            failed = value == nil
        }
    }

    private struct ReplayCanvas: UIViewRepresentable {
        let drawing: PKDrawing
        let size: CGSize
        func makeUIView(context: Context) -> PKCanvasView {
            let view = PKCanvasView()
            view.overrideUserInterfaceStyle = .light
            view.backgroundColor = .white
            view.drawingGestureRecognizer.isEnabled = false
            return view
        }
        func updateUIView(_ canvas: PKCanvasView, context: Context) {
            let scale = OutputLayout.paperScale(width: size.width)
            canvas.minimumZoomScale = min(scale, 1)
            canvas.maximumZoomScale = max(scale, 1)
            canvas.zoomScale = scale
            canvas.minimumZoomScale = scale
            canvas.maximumZoomScale = scale
            if canvas.drawing != drawing { canvas.drawing = drawing }
            let height = max(size.height, drawing.bounds.maxY * scale + 44)
            canvas.contentSize = CGSize(width: size.width, height: height)
            if let stroke = drawing.strokes.last {
                let y = max(0, min(height - size.height, stroke.renderBounds.midY * scale - size.height / 2))
                canvas.contentOffset = .init(x: 0, y: y)
            }
        }
    }
}
