import SwiftUI

struct ChapterEditor: View {
    @State private var form: ChapterForm
    let apply: (ChapterDraft) -> Void

    init(form: ChapterForm, apply: @escaping (ChapterDraft) -> Void) {
        _form = State(initialValue: form)
        self.apply = apply
    }

    var body: some View {
        let preview = form.preview
        Form {
            Section {
                LabeledContent {
                    Text(form.chapter.pageLabel).foregroundStyle(.secondary)
                } label: {
                    Text(form.chapter.title).font(.headline)
                }
                if form.modes.count > 1 {
                    Picker("调整方式", selection: $form.mode) {
                        ForEach(form.modes, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            switch form.mode {
            case .edit:
                ChapterFields(title: $form.title, page: $form.startPage, range: form.startRange, splitting: false)
            case .split:
                if let range = form.splitRange {
                    ChapterFields(title: $form.splitTitle, page: $form.splitPage, range: range, splitting: true)
                }
            case .merge:
                mergeOptions
            }
            if let preview { result(preview) }
        }
        .listSectionSpacing(.compact)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("调整章节")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("预览") {
                    if let preview { apply(preview) }
                }
                .disabled(preview == nil)
                .accessibilityIdentifier("chapters.preview")
            }
        }
    }

    private var mergeOptions: some View {
        let chapters = form.draft.chapters
        return Section {
            Picker("合并方向", selection: $form.mergePrevious) {
                if form.index > 0 {
                    Text("与上一章合并 · \(chapters[form.index - 1].title)").tag(true)
                }
                if form.index + 1 < chapters.count {
                    Text("与下一章合并 · \(chapters[form.index + 1].title)").tag(false)
                }
            }
            .pickerStyle(.inline)
        } footer: {
            Text("保留靠前的章节名称。预览后仍可改名。")
        }
    }

    private func result(_ preview: ChapterDraft) -> some View {
        let changed = preview.changes(from: form.draft.chapters)
        return Section {
            ForEach(changed) { chapter in
                LabeledContent(chapter.title, value: chapter.pageLabel)
            }
        } header: {
            Text("调整后")
        } footer: {
            Text("点「预览」核对整本目录，再点「保存」生效。")
        }
    }
}

/// 横屏键盘会占去约半屏，章名与页码放在连续两行，较大字号下也可用「下一项」转到页码。
private struct ChapterFields: View {
    @Binding var title: String
    @Binding var page: String
    let range: ClosedRange<Int>
    let splitting: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var pageFocused: Bool
    @State private var pageSelection: TextSelection?

    var body: some View {
        let name = splitting ? "新章起始页" : "起始页"
        let titleLabel = splitting ? "新章节名称" : "章节名称"
        let canMove = range.lowerBound != range.upperBound
        let number = ChapterForm.pageNumber(page)
        let valid = number.map(range.contains) ?? false
        let titleLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        Section {
            titleLayout {
                Text(titleLabel).accessibilityHidden(true)
                TextField(splitting ? "为拆出的章节命名" : "输入章节名称", text: $title)
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                    .accessibilityLabel(titleLabel)
                    .accessibilityIdentifier(splitting ? "chapters.newTitle" : "chapters.title")
                    .submitLabel(canMove ? .next : .done)
                    .onSubmit { pageFocused = canMove }
            }
            if !canMove {
                LabeledContent(name, value: "第 \(range.lowerBound) 页")
            } else {
                HStack {
                    Text(name)
                    Spacer()
                    TextField("页码", text: $page, selection: $pageSelection)
                        .focused($pageFocused)
                        .onChange(of: pageFocused) {
                            // 只在进入页码栏时全选，后续仍可移动光标逐位编辑。
                            if pageFocused {
                                pageSelection = TextSelection(range: page.startIndex..<page.endIndex)
                            }
                        }
                        .multilineTextAlignment(.trailing)
                        // iPad 的浮动数字小键盘会向上盖住「预览」。
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done)
                        .onSubmit { pageFocused = false }
                        .monospacedDigit()
                        .frame(minWidth: 68)
                        .accessibilityLabel(name)
                        .accessibilityIdentifier(splitting ? "chapters.splitPage" : "chapters.start")
                    Stepper(name, value: Binding(
                        get: { valid ? number ?? range.lowerBound : range.lowerBound },
                        set: { page = String($0) }
                    ), in: range).labelsHidden()
                }
            }
        } footer: {
            if canMove {
                let hint = splitting ? "从这一页起，直到本章末页归入新章。" : "上一章的末页将随之调整。"
                Text("可填 PDF 第 \(range.lowerBound)–\(range.upperBound) 页。\(hint)")
                    .foregroundStyle(valid ? Color.secondary : .red)
            } else if range.lowerBound == 1 {
                Text("第一章从 PDF 第 1 页开始。")
            } else {
                Text("只有第 \(range.lowerBound) 页可作为起点。")
            }
        }
    }
}
