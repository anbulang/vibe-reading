import Foundation

/// 详情页每种操作独立保留输入，只有点「预览」才会把结果交回整本目录。
struct ChapterForm {
    enum Mode: String, CaseIterable {
        case edit = "编辑"
        case split = "拆分"
        case merge = "合并"
    }

    let draft: ChapterDraft
    let index: Int
    let startRange: ClosedRange<Int>
    let splitRange: ClosedRange<Int>?
    var mode = Mode.edit
    var title: String
    var startPage: String
    var splitTitle = ""
    var splitPage: String
    var mergePrevious: Bool

    init?(draft: ChapterDraft, index: Int, readingPageIndex: Int) {
        guard let starts = draft.startPages(at: index) else { return nil }
        self.draft = draft
        self.index = index
        startRange = starts
        splitRange = draft.splitPages(at: index)
        let chapter = draft.chapters[index]
        title = chapter.title
        startPage = String(chapter.pages.lowerBound + 1)
        if let splitRange {
            let page = chapter.pages.contains(readingPageIndex) ? readingPageIndex + 1 : splitRange.lowerBound
            splitPage = String(max(page, splitRange.lowerBound))
        } else {
            splitPage = ""
        }
        mergePrevious = index > 0
    }

    var chapter: Chapter { draft.chapters[index] }

    var modes: [Mode] {
        Mode.allCases.filter { mode in
            switch mode {
            case .edit: true
            case .split: splitRange != nil
            case .merge: draft.chapters.count > 1
            }
        }
    }

    static func pageNumber(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let digits = value.applyingTransform(.fullwidthToHalfwidth, reverse: false),
              digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    var preview: ChapterDraft? {
        let edit: ChapterEdit
        switch mode {
        case .edit:
            guard let page = Self.pageNumber(startPage) else { return nil }
            edit = .update(title: title, firstPage: page)
        case .split:
            guard let page = Self.pageNumber(splitPage) else { return nil }
            edit = .split(title: splitTitle, firstPage: page)
        case .merge:
            edit = mergePrevious ? .mergePrevious : .mergeNext
        }
        var next = draft
        do { try next.apply(edit, at: index) } catch { return nil }
        return next.chapters == draft.chapters ? nil : next
    }
}
