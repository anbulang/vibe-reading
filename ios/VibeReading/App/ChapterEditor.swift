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
                VStack(alignment: .leading, spacing: 5) {
                    Text(form.chapter.title).font(.headline)
                    Text(form.chapter.pageLabel).foregroundStyle(.secondary)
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
                Section("章节名称") {
                    TextField("章节名称", text: $form.title)
                        .accessibilityIdentifier("chapters.title")
                }
                ChapterPageField(name: "起始页", text: $form.startPage, range: form.startRange,
                                 identifier: "chapters.start", hint: "上一章的末页将随之调整。")
            case .split:
                Section("新章节名称") {
                    TextField("为拆出的章节命名", text: $form.splitTitle)
                        .accessibilityIdentifier("chapters.newTitle")
                }
                if let range = form.splitRange {
                    ChapterPageField(name: "新章起始页", text: $form.splitPage, range: range,
                                     identifier: "chapters.splitPage", hint: "从这一页起，直到本章末页归入新章。")
                }
            case .merge:
                mergeOptions
            }
            if let preview { result(preview) }
        }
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

private struct ChapterPageField: View {
    let name: String
    @Binding var text: String
    let range: ClosedRange<Int>
    let identifier: String
    let hint: String

    var body: some View {
        let number = ChapterForm.pageNumber(text)
        let valid = number.map(range.contains) ?? false
        Section {
            if range.lowerBound == range.upperBound {
                LabeledContent(name, value: "第 \(range.lowerBound) 页")
            } else {
                HStack {
                    Text(name)
                    Spacer()
                    TextField("页码", text: $text)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                        .monospacedDigit()
                        .frame(minWidth: 68)
                        .accessibilityLabel(name)
                        .accessibilityIdentifier(identifier)
                    Stepper(name, value: Binding(
                        get: { valid ? number ?? range.lowerBound : range.lowerBound },
                        set: { text = String($0) }
                    ), in: range).labelsHidden()
                }
            }
        } footer: {
            if range.lowerBound != range.upperBound {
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
