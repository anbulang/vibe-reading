import Foundation

enum LibraryLayout: String, CaseIterable, Sendable {
    case grid, list

    static let spacing: CGFloat = 16

    /// 使用实际书库宽度和随动态字号变化的目标列宽。即使窗口比目标列宽窄也能显示一列。
    func columnCount(width: CGFloat, minimum: CGFloat) -> Int {
        guard self == .grid, width.isFinite, minimum.isFinite, minimum > 0 else { return 1 }
        let columns = ((width + Self.spacing) / (minimum + Self.spacing)).rounded(.down)
        return max(1, Int(exactly: columns) ?? 1)
    }

    static func preferenceKey(for root: URL) -> String {
        let key = "vr.library.layout"
        guard root != BookLibrary.defaultRoot else { return key }
        // 隔离样书位于独立的 UUID 目录里，重开同一份样书时仍能恢复选择。
        return "\(key).\(root.deletingLastPathComponent().lastPathComponent).\(root.lastPathComponent)"
    }
}
