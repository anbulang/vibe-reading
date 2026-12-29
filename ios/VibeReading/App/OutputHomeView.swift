import SwiftUI

struct OutputHomeView: View {
    let home: OutputHome
    let resume: Bool
    let select: (OrganizationRoute) -> Void
    let read: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if home.rows.isEmpty {
            ContentUnavailableView {
                Label("整理好的章节脑图会出现在这里", systemImage: "point.3.connected.trianglepath.dotted")
            } description: {
                if home.unavailable.isEmpty { Text("读到章末会在本机整理，也可以在目录里点「整理本章」。") }
                else { unavailable }
            } actions: {
                Button(resume ? "继续阅读" : "去书库") { if resume { read() } else { dismiss() } }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("output.empty")
            }
        } else {
            List {
                if !home.unavailable.isEmpty { unavailable }
                if let next = home.continuation {
                    Section("接着上次") { row(next, featured: true).accessibilityIdentifier("output.continue") }
                }
                if let recent = home.recent {
                    Section("最近整理") { row(recent, featured: true).accessibilityIdentifier("output.recent") }
                }
                Section {
                    let groups = Dictionary(grouping: home.rows, by: \.route.bookID)
                    ForEach(bookIDs, id: \.self) { id in
                        if let entries = groups[id], let first = entries.first {
                            Label(first.bookTitle, systemImage: "book.closed").font(.headline)
                                .padding(.top, 6).accessibilityAddTraits(.isHeader)
                            ForEach(entries) { entry in
                                row(entry, featured: false).accessibilityIdentifier("output.chapter")
                            }
                        }
                    }
                } header: { Text("我的输出") }
            }
        }
    }

    private var bookIDs: [String] {
        var seen = Set<String>()
        return home.rows.compactMap { seen.insert($0.route.bookID).inserted ? $0.route.bookID : nil }
    }

    private var unavailable: some View {
        Label("这些书的材料暂时无法读取，已保留存档。\(home.unavailable.joined(separator: "、"))",
              systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
    }

    private func row(_ entry: OutputHome.Row, featured: Bool) -> some View {
        Button { select(entry.route) } label: {
            HStack(spacing: 14) {
                if featured {
                    Image(systemName: entry.isDraft ? "pencil.and.outline" : "point.3.connected.trianglepath.dotted")
                        .font(.title2).foregroundStyle(.tint).frame(width: 50, height: 56)
                        .background(.tint.opacity(0.08), in: .rect(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: 5) {
                    if featured { Text(entry.bookTitle).font(.caption).foregroundStyle(.secondary) }
                    Text(entry.chapter.title).font(featured ? .title3.weight(.semibold) : .body.weight(.medium))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if entry.legacy { Text("旧目录").foregroundStyle(.orange) }
                        Text(entry.chapter.pageLabel)
                        Text(entry.damaged ? "存档需核对" : entry.isDraft ? "草稿" : entry.preview == nil ? "已整理" : "已讲解")
                    }.font(.caption).foregroundStyle(.secondary)
                    if let text = entry.preview { Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .frame(minHeight: 54).padding(.vertical, featured ? 8 : 3).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
