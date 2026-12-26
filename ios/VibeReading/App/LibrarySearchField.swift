import SwiftUI

/// 焦点与筛选条件分开。收键盘、进设置或更换视图都不应重置关键词。
struct LibrarySearchField: View {
    @Binding var query: String
    @FocusState.Binding var focused: Bool
    var identifier = "library.search"

    var body: some View {
        HStack(spacing: 0) {
            Button { focused = true } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(focused ? Color.accentColor : .secondary)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityHidden(true)
            TextField("搜索书名", text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .padding(.vertical, 8)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { focused = false }
                .accessibilityLabel("搜索书名")
                .accessibilityIdentifier(identifier)
            if !query.isEmpty {
                Button {
                    query = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("清空书名")
                .accessibilityIdentifier(identifier + ".clear")
            }
        }
        .padding(.trailing, query.isEmpty ? 12 : 0)
        .font(.body)
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 11)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                .stroke(focused ? Color.accentColor : Color(uiColor: .separator).opacity(0.4),
                        lineWidth: focused ? 1.5 : 0.5)
                .padding(.vertical, 3)
        }
    }
}

struct LibraryTools<ImportMenu: View>: View {
    let width: CGFloat
    let count: Int
    let searching: Bool
    @Binding var query: String
    @FocusState.Binding var focused: Bool
    @Binding var sort: LibrarySort
    @Binding var layout: LibraryLayout
    let selecting: Bool
    let select: () -> Void
    @ViewBuilder let importMenu: () -> ImportMenu
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false

    private var placement: LibraryLayout.SearchPlacement {
        LibraryLayout.searchPlacement(width: width, accessibility: typeSize.isAccessibilitySize,
                                      expanded: expanded || focused, query: query)
    }

    // 可用宽度按书目栏计算。分屏时将操作独立成行，避免挤掉搜索词和视图切换。
    private var separateActions: Bool { width < 660 || typeSize > .xLarge }

    private var selectButton: some View {
        Button(action: select) {
            Text("选择")
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("library.select")
    }

    var body: some View {
        VStack(spacing: 4) {
            if !selecting && separateActions {
                HStack {
                    selectButton
                    Spacer()
                    importMenu()
                }
            }
            if placement == .expanded {
                HStack(spacing: 12) {
                    LibrarySearchField(query: $query, focused: $focused)
                        .onAppear {
                            if expanded { focused = true }
                        }
                    Button("取消") {
                        expanded = false
                        focused = false
                        query = ""
                    }
                    .fixedSize()
                    .frame(minHeight: 44)
                    .accessibilityLabel("取消搜索")
                    .accessibilityIdentifier("library.search.cancel")
                }
            }
            HStack(spacing: width < 440 ? 6 : 12) {
                if !selecting && !separateActions { selectButton }
                if placement == .inline {
                    LibrarySearchField(query: $query, focused: $focused)
                        .frame(width: min(292, width * 0.32))
                } else if placement == .button {
                    Button { expanded = true } label: {
                        Image(systemName: "magnifyingglass")
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel("搜索书名")
                    .accessibilityIdentifier("library.search.show")
                }
                Spacer(minLength: 0)
                Text("\(count) 本")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel(searching ? "搜索结果，\(count) 本" : "共 \(count) 本")
                    .accessibilityIdentifier("library.count")
                LibrarySortMenu(sort: $sort)
                LibraryLayoutPicker(layout: $layout)
                    .frame(width: 104)
                if !selecting && !separateActions { importMenu() }
            }
        }
        .padding(.horizontal, width < 440 ? 12 : 20)
        .padding(.vertical, 8)
        .background(Color(uiColor: .systemGroupedBackground))
        .onChange(of: focused) { if !focused { expanded = false } }
    }
}
