import SwiftUI

/// 窗口变窄时沿用同一份分组与选择，只有入口从侧栏变为菜单。
struct LibrarySidebar: View {
    let catalog: LibraryCatalog
    @Binding var scope: LibraryScope
    let compact: Bool
    let selecting: Bool
    let manage: () -> Void
    let settings: () -> Void

    private var title: String {
        switch scope {
        case .all: "全部"
        case .ungrouped: "未分组"
        case .group(let id): catalog.groups.first(where: { $0.id == id })?.name ?? "全部"
        }
    }

    var body: some View {
        if compact {
            HStack(spacing: 8) {
                scopeMenu
                Spacer(minLength: 0)
                if !selecting {
                    manageButton.labelStyle(.iconOnly)
                    settingsButton.labelStyle(.iconOnly)
                }
            }
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        options
                        if !selecting { manageButton.padding(.horizontal, 12) }
                    }
                    .padding(12)
                }
                if !selecting {
                    Divider().padding(.horizontal, 16)
                    settingsButton
                        .padding(.horizontal, 24)
                        .padding(.vertical, 8)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground))
        }
    }

    private var settingsButton: some View {
        Button(action: settings) {
            Label("设置", systemImage: "gearshape")
                .frame(minWidth: 44, maxWidth: compact ? 44 : .infinity, minHeight: 44,
                       alignment: compact ? .center : .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("library.settings")
    }

    private var manageButton: some View {
        Button(action: manage) {
            Label("管理分组", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("library.manageGroups")
    }

    private var scopeMenu: some View {
        Menu { options } label: {
            HStack(spacing: 7) {
                Image(systemName: scope == .all ? "books.vertical" : "folder")
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.headline)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("查看分组，\(title)")
        .accessibilityIdentifier("library.scope")
    }

    @ViewBuilder private var options: some View {
        option("全部", icon: "books.vertical", count: catalog.books.count, scope: .all, id: "all")
        option("未分组", icon: "tray", count: catalog.ungroupedCount, scope: .ungrouped, id: "ungrouped")
        if !compact {
            Text("我的分组")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 22)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        } else if !catalog.groups.isEmpty {
            Divider()
        }
        ForEach(catalog.groups) { group in
            option(group.name, icon: "folder", count: group.bookIDs.count,
                   scope: .group(group.id), id: group.id.uuidString)
        }
    }

    private func option(_ name: String, icon: String, count: Int, scope value: LibraryScope, id: String) -> some View {
        let selected = value == scope
        let label = "\(name) · \(count) 本"
        return Button { scope = value } label: {
            if compact {
                if selected { Label(label, systemImage: "checkmark") }
                else { Text(label) }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .symbolVariant(selected ? .fill : .none)
                        .frame(width: 24)
                        .foregroundStyle(.tint)
                    Text(name).lineLimit(2).fontWeight(selected ? .semibold : .regular)
                    Spacer(minLength: 0)
                    Text(count, format: .number)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(selected ? Color.accentColor : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(minHeight: 46)
                .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 10))
                .contentShape(Rectangle())
            }
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("library.scope.\(id)")
    }
}

struct LibraryLayoutPicker: View {
    @Binding var layout: LibraryLayout

    var body: some View {
        Picker("书库视图", selection: $layout) {
            Image(systemName: "square.grid.2x2")
                .accessibilityLabel("网格")
                .tag(LibraryLayout.grid)
            Image(systemName: "list.bullet")
                .accessibilityLabel("列表")
                .tag(LibraryLayout.list)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .accessibilityIdentifier("library.layout")
    }
}
