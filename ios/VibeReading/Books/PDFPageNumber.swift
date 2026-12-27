import Foundation

/// 目录编辑与阅读跳页均使用从 1 开始的 PDF 物理页码。
enum PDFPageNumber {
    static func parse(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let digits = value.applyingTransform(.fullwidthToHalfwidth, reverse: false),
              digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }
}

extension Book {
    func pageIndex(for text: String) -> Int? {
        guard let page = PDFPageNumber.parse(text), page > 0, page <= pageCount else { return nil }
        return page - 1
    }
}
