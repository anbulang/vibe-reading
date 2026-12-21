import SwiftUI

struct ChapterManager: View {
    let session: ReaderSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: ChapterDraft
    @State private var path: [Int] = []
    @State private var positioned = false
    @State private var saving = false
    @State private var failure: String?

    init(session: ReaderSession, book: Book) {
        self.session = session
        _draft = State(initialValue: ChapterDraft(book: book))
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize {
                    summary
                    Divider()
                }
                chapterList
            }
            .navigationTitle(typeSize.isAccessibilitySize && draft.hasChanges ? "章节预览" : "管理章节")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("chapters.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView("正在保存章节")
                    } else {
                        Button("保存", action: save)
                            .disabled(!draft.hasChanges || !session.canManageChapters)
                            .accessibilityIdentifier("chapters.save")
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("撤销上一步", systemImage: "arrow.uturn.backward") { draft.undo() }
                        .disabled(!draft.canUndo)
                        .accessibilityIdentifier("chapters.undo")
                    Spacer()
                    Button("恢复自动目录") { draft.reset() }
                        .disabled(!draft.canReset)
                        .accessibilityIdentifier("chapters.reset")
                }
            }
            .navigationDestination(for: Int.self) { start in
                if let index = draft.chapters.firstIndex(where: { $0.id == start }),
                   let form = ChapterForm(draft: draft, index: index, readingPageIndex: session.page) {
                    ChapterEditor(form: form) { preview in
                        path.removeAll()
                        draft = preview
                    }
                }
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(draft.hasChanges || !path.isEmpty || saving)
        .alert("章节未保存", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("知道了", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(draft.book.title).font(.headline).lineLimit(2)
            Text("PDF 共 \(draft.book.pageCount) 页 · \(draft.chapters.count) 章 · 当前第 \(session.page + 1) 页")
                .font(.subheadline).foregroundStyle(.secondary)
            if draft.hasChanges {
                Label("预览中，保存后生效。原书和批注保持不变。", systemImage: "eye")
                    .foregroundStyle(Color.accentColor)
            } else if draft.chapters.contains(where: \.needsReview) {
                Label("已标出需要核对的章节。点章节可改名、拆分或合并。", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                Text("点章节可改名、调整起始页、拆分或合并。").foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.vertical, 12)
    }

    private var chapterList: some View {
        let pages = session.record.cards.items.compactMap { card in
            card.source.page.bookID == draft.book.id ? card.source.page.index : nil
        }
        let counts = draft.cardCounts(on: pages)
        let original = Set(draft.book.chapters)
        return ScrollViewReader { proxy in
            List {
                // 辅助字号下让说明随章节滚动，给目录留出完整的可操作区域。
                if typeSize.isAccessibilitySize {
                    summary
                        .accessibilityElement(children: .contain)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                ForEach(Array(draft.chapters.enumerated()), id: \.element.id) { index, chapter in
                    let current = chapter.pages.contains(session.page)
                    let changed = !original.contains(chapter)
                    Button { path.append(chapter.id) } label: {
                        ChapterRow(chapter: chapter, count: counts[index], current: current, changed: changed)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chapters.row.\(chapter.id + 1)")
                    .id(chapter.id)
                }
            }
            .listStyle(.insetGrouped)
            .accessibilityIdentifier("chapters.list")
            .onAppear {
                guard !positioned, let current = draft.chapters.first(where: { $0.pages.contains(session.page) }) else { return }
                positioned = true
                if typeSize.isAccessibilitySize, current.id == draft.chapters.first?.id { return }
                proxy.scrollTo(current.id, anchor: .center)
            }
        }
    }

    private func save() {
        guard !saving, draft.hasChanges else { return }
        saving = true
        Task {
            do {
                try await session.saveChapters(draft)
                session.notice("已保存章节")
                dismiss()
            } catch {
                failure = (error as? ChapterStoreError)?.errorDescription ?? "原目录保持不变。请检查可用空间后再点「保存」。"
                saving = false
            }
        }
    }
}

private struct ChapterRow: View {
    let chapter: Chapter
    let count: Int
    let current: Bool
    let changed: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    if current {
                        Text("当前").font(.caption.weight(.medium)).fixedSize()
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .foregroundStyle(Color.accentColor)
                            .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 5))
                            .accessibilityLabel("当前章节")
                    }
                    Text(chapter.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { metadata }
                    VStack(alignment: .leading, spacing: 4) { metadata }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var metadata: some View {
        Text(chapter.pageLabel).monospacedDigit()
        Text("\(count) 张卡片")
        if changed { Text("已调整").foregroundStyle(Color.accentColor) }
        if chapter.needsReview { Label("待核对", systemImage: "exclamationmark.circle") }
    }
}
