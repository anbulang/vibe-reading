import CryptoKit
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

enum PDFText {
    static let headingMargins = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)

    // PDFKit 可能提取出部首，仅在匹配副本上替换。引文、行框和范围始终取自原文。
    static func matchingText(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: \.properties.isRadical) else { return text }
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x2F00...0x2FD5: // 仅对康熙部首做兼容分解，保留单位中的上标等其他符号。
                result += String(scalar).decomposedStringWithCompatibilityMapping
            case 0x2EDB: // 简体风部首没有兼容分解，按 Unicode 等价表处理。
                result += "风"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    // 印刷书名可能带有书名号、额外字间距。只在本机比较，同名不同书不共用摘要。
    static func titleDigest(_ title: String, bookID: String) -> Data {
        let name = matchingText(title.libraryNameKey.trimmingCharacters(in: headingMargins))
            .filter { !$0.isWhitespace }.precomposedStringWithCanonicalMapping
        return Data(SHA256.hash(data: Data((bookID + "\u{0}" + name).utf8)))
    }
}
