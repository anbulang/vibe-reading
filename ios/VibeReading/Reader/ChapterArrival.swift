import Foundation

/// 只把实际滚动产生的前向越界或末页露出页底视为到达。定位与布局只更新下次比较的起点。
struct ChapterArrival {
    private var bookID: String?
    private var revision: UUID?
    private var departure: Chapter?
    private var previous: Int?
    private var bottom = false

    mutating func observe(book: Book, page: Int, bottomVisible: Bool, scrolling: Bool, forward: Bool = true) -> Chapter? {
        // 手势开始前先用静止位置定章。逐页回调、惯性及反向回弹都不能改成沿途章节。
        if !scrolling || bookID != book.id || revision != book.chapterRevision {
            departure = book.chapter(containing: page)
        }
        defer {
            bookID = book.id
            revision = book.chapterRevision
            previous = page
            bottom = bottomVisible
        }
        guard scrolling, forward, bookID == book.id, revision == book.chapterRevision,
              let previous, let chapter = departure, book.chapter(containing: page) != nil,
              page >= previous else { return nil }
        let end = chapter.pages.upperBound
        guard page >= end || (page == end - 1 && bottomVisible && (page != previous || !bottom)) else { return nil }
        departure = nil
        return chapter
    }
}
