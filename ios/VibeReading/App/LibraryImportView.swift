import SwiftUI

struct LibraryImportRequest: Hashable {
    let id = UUID()
    let files: [URL]
}

struct LibraryImportView: View {
    let request: LibraryImportRequest
    let library: BookLibrary
    let update: (LibraryCatalog) -> Void
    let select: (Set<String>) -> Void
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var progress: LibraryImportProgress?
    @State private var operation: Task<LibraryImportReport, Never>?
    @State private var stopping = false
    @State private var report: LibraryImportReport?

    var body: some View {
        Group {
            if let report {
                LibraryImportResults(report: report) {
                    select(report.importedIDs)
                    dismiss()
                }
            } else {
                LibraryImportStatus(progress: progress, stopping: stopping)
            }
        }
        .navigationTitle(report == nil ? "正在导入" : "导入结果")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            if report == nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("停止") {
                        stopping = true
                        operation?.cancel()
                    }
                    .disabled(stopping || operation == nil)
                    .accessibilityHint("已导入的书会保留")
                    .accessibilityIdentifier("library.import.stop")
                }
            } else {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        done()
                        dismiss()
                    }
                    .accessibilityIdentifier("library.import.done")
                }
            }
        }
        .task(id: request.id) { await run() }
    }

    private func run() async {
        guard operation == nil, report == nil else { return }
        let job = Task {
            await library.importPDFs(request.files) { next in
                Task { @MainActor in
                    guard report == nil, next.completed > (progress?.completed ?? -1) else { return }
                    progress = next
                }
            }
        }
        operation = job
        let result = await withTaskCancellationHandler {
            await job.value
        } onCancel: {
            job.cancel()
        }
        if let catalog = result.catalog { update(catalog) }
        report = result
        operation = nil
    }
}

private struct LibraryImportStatus: View {
    let progress: LibraryImportProgress?
    let stopping: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "books.vertical")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                if let progress {
                    Text(stopping ? "正在停止…" : "正在处理第 \(progress.completed + 1) 份，共 \(progress.total) 份")
                        .font(.headline)
                    ProgressView(value: Double(progress.completed), total: Double(progress.total))
                        .accessibilityLabel("导入进度")
                        .accessibilityValue("已完成 \(progress.completed) 份，共 \(progress.total) 份")
                        .accessibilityIdentifier("library.import.progress")
                    Text(verbatim: progress.fileName)
                        .font(.body)
                        .lineLimit(3)
                        .truncationMode(.middle)
                } else {
                    ProgressView(stopping ? "正在停止…" : "正在核对书库…")
                }
                Text(stopping ? "请稍候，已导入的书会保留。" : "重复的书会自动跳过。停止后保留已导入的书。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

private struct LibraryImportResults: View {
    let report: LibraryImportReport
    let select: () -> Void

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if !report.unprocessed.isEmpty {
                        Label("已停止导入", systemImage: "pause.circle")
                            .foregroundStyle(.secondary)
                    }
                    Text(report.summary)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("library.import.summary")
                    if !report.imported.isEmpty {
                        Text("新书已加入「未分组」。可选中新书一起分组。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            section("失败", symbol: "exclamationmark.triangle", color: .orange, entries: report.failed)
            section("未处理", symbol: "pause.circle", color: .secondary, entries: report.unprocessed)
            section("跳过", symbol: "doc.on.doc", color: .secondary, entries: report.skipped)
            section("已导入", symbol: "checkmark.circle", color: .green, entries: report.imported)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !report.importedIDs.isEmpty {
                Button(action: select) {
                    Label("选中新书", systemImage: "checkmark.circle")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint("清空筛选并选中本次导入的 \(report.imported.count) 本新书")
                .accessibilityIdentifier("library.import.select")
                .padding()
                .background(.bar)
            }
        }
    }

    @ViewBuilder private func section(_ title: String, symbol: String, color: Color,
                                      entries: [LibraryImportEntry]) -> some View {
        if !entries.isEmpty {
            Section("\(title) · \(entries.count) 份") {
                ForEach(entries) { entry in
                    let detail = report.detail(for: entry)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: symbol).foregroundStyle(color)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: entry.fileName).font(.headline)
                            Text(detail).foregroundStyle(.secondary).font(.subheadline)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(title)，\(entry.fileName)，\(detail)")
                    .accessibilityIdentifier("library.import.entry.\(entry.id)")
                }
            }
        }
    }
}

#if DEBUG
#Preview("批量导入中") {
    NavigationStack {
        LibraryImportStatus(progress: LibraryImportProgress(completed: 2, total: 6, fileName: "第一学期 · 教材.pdf"),
                            stopping: false)
    }
}
#endif
