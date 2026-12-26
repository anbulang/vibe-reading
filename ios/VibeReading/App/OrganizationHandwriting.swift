import SwiftUI

struct OrganizationHandwriting: View {
    let session: ReaderSession
    let chapter: Chapter
    let cards: ChapterCards
    let generation: UUID
    @Binding var display: OrganizationOutputState
    let actions: OrganizationActions
    @State private var candidates: [InkCandidate] = []
    @State private var scanned: UUID?
    @State private var failed = false
    @State private var refresh = 0

    private struct Load: Equatable {
        let generation: UUID
        let refresh: Int
    }

    var body: some View {
        let loading = scanned != generation
        VStack(alignment: .leading, spacing: 12) {
            Label("建议收录", systemImage: "pencil.tip").font(.headline)
            Text("先核对原迹与识别文字。未收录的手写只在本机处理，原页笔迹始终保留。")
                .font(.footnote).foregroundStyle(.secondary)
            if loading { ProgressView("正在查找本章手写…") }
            if failed {
                Text("手写暂时无法读取，请核对原页。").foregroundStyle(.orange)
                Button("重试读取") { refresh += 1 }
                OrganizationInkRecovery(drafts: display.retainedInkDrafts)
            } else if !loading && candidates.isEmpty {
                Text("没有待收录的手写。").foregroundStyle(.secondary)
            }
            ForEach(candidates) { candidate in
                Divider()
                OrganizationInkCandidate(candidate: candidate, targets: cards.items.filter {
                    $0.source.page.bookID == candidate.page.bookID && chapter.pages.contains($0.source.page.index)
                }, actions: actions, text: Binding(
                    get: { display.inkCorrection(for: candidate) ?? candidate.copy.recognizedText ?? "" },
                    set: { display.correctInk($0, candidate: candidate, for: generation) }
                ))
                .disabled(loading || failed)
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .task(id: Load(generation: generation, refresh: refresh)) {
            scanned = nil
            failed = false
            await session.ink.flush()
            do {
                let found = try await session.organization.inkSuggestions(for: chapter)
                try Task.checkCancellation()
                guard display.canPersist(generation) else { return }
                display.receiveInk(found, for: generation)
                candidates = found
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                candidates = []
                failed = true
            }
            scanned = generation
        }
    }
}

private struct OrganizationInkCandidate: View {
    let candidate: InkCandidate
    let targets: [ReadingCard]
    let actions: OrganizationActions
    @Binding var text: String
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { actions.locate(.candidate(candidate)) } label: {
                Label("核对原页 · 第 \(candidate.page.index + 1) 页", systemImage: "book").frame(minHeight: 44)
            }
            InkPreview(copy: candidate.copy, height: 150)
            TextField("可填写或修正识别文字", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("organization.ocr")
            Text("留空只保留原迹，不再识别。填写的文字会随已收录材料参与整理。")
                .font(.footnote).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack { controls }
                VStack(alignment: .leading) { controls }
            }.buttonStyle(.bordered)
            if choosing {
                Text("选择同章原卡").font(.subheadline.weight(.medium))
                ForEach(targets) { card in
                    Button { actions.save(.ink(candidate, text: text, target: card)) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("第 \(card.source.page.index + 1) 页 · \(card.customTitle ?? card.source.title)")
                                .multilineTextAlignment(.leading)
                            if let copy = card.attachments.first, card.source.text == nil {
                                InkPreview(copy: copy, height: 60)
                            }
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        Button("生成卡片") { actions.save(.ink(candidate, text: text, target: nil)) }
        if !targets.isEmpty {
            Button(choosing ? "收起选卡" : "加入已有卡片") { choosing.toggle() }
        }
        Button("忽略") { actions.save(.ignore(candidate)) }
    }
}

struct OrganizationInkRecovery: View {
    let drafts: [OrganizationOutputState.InkDraft]

    var body: some View {
        if !drafts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("尚未收录的手写修正", systemImage: "pencil.line").font(.headline)
                Text("仅在当前输出页保留。可以长按复制，重读后将按原笔迹核对。")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(drafts) { draft in
                    Text("第 \(draft.page.index + 1) 页").font(.subheadline.bold())
                    if draft.text.isEmpty {
                        Text("已留空，仅保留原迹").foregroundStyle(.secondary)
                    } else {
                        Text(draft.text).textSelection(.enabled)
                    }
                }
            }
            .padding().frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        }
    }
}
