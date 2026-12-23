import Foundation

extension String {
    /// 只用于判断空名和重名。忽略粘贴带入的不可见边界，显示时保留原来的组合表情和字形。
    var libraryNameKey: String {
        let scalars = unicodeScalars
        func visible(_ scalar: Unicode.Scalar) -> Bool {
            !scalar.properties.isWhitespace && !scalar.properties.isDefaultIgnorableCodePoint
        }
        guard let first = scalars.firstIndex(where: visible), let last = scalars.lastIndex(where: visible)
        else { return "" }
        return String(scalars[first...last])
    }
}
