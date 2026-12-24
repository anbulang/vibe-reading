import Foundation

enum LibraryLayout: String, CaseIterable, Sendable {
    case grid, list

    static let spacing: CGFloat = 16
    static let menuTarget: CGFloat = 44
    static let listRowInset: CGFloat = 12

    /// 宽列表居中，连同行内留白让「更多」避开贴边的辅助触控。缩窄时优先保留书名空间。
    func sideMargin(available width: CGFloat) -> CGFloat {
        guard self == .list, width.isFinite else { return 20 }
        return min(80, max(20, (width - 410) / 2))
    }

    /// 分屏时给书目留出至少三列常规封面的空间。辅助字号改用菜单，避免压缩组名。
    static func sidebarWidth(available width: CGFloat, accessibility: Bool) -> CGFloat {
        guard width.isFinite, width >= 800, !accessibility else { return 0 }
        return min(280, max(224, (width * 0.22).rounded()))
    }

    enum SearchPlacement { case inline, button, expanded }

    /// 使用扣除侧栏后的宽度。紧凑时只折叠空搜索，避免失焦或分屏后留下不可见的筛选。
    static func searchPlacement(width: CGFloat, accessibility: Bool, expanded: Bool, query: String) -> SearchPlacement {
        if width.isFinite, width >= 560, !accessibility { return .inline }
        return expanded || !query.isEmpty ? .expanded : .button
    }

    /// 书名、页码按系统字号排版，菜单图标在独立的触控区域内缩放。
    static func menuSymbol(scaled: CGFloat) -> CGFloat {
        min(scaled, menuTarget - 4)
    }

    /// 使用实际书库宽度和随动态字号变化的目标列宽。即使窗口比目标列宽窄也能显示一列。
    func columnCount(width: CGFloat, minimum: CGFloat) -> Int {
        guard self == .grid, width.isFinite, minimum.isFinite, minimum > 0 else { return 1 }
        let columns = ((width + Self.spacing) / (minimum + Self.spacing)).rounded(.down)
        return max(1, Int(exactly: columns) ?? 1)
    }

    static func preferenceKey(for root: URL) -> String {
        LibraryPreference.key("layout", for: root)
    }
}

enum LibraryPreference {
    static func key(_ setting: String, for root: URL) -> String {
        let key = "vr.library.\(setting)"
        guard root != BookLibrary.defaultRoot else { return key }
        // 隔离样书位于独立的 UUID 目录里，重开同一份样书时仍能恢复选择。
        return "\(key).\(root.deletingLastPathComponent().lastPathComponent).\(root.lastPathComponent)"
    }
}
