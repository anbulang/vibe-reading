import Foundation

/// 只把实际滚动产生的前向越界或末页露出页底视为到达。定位与布局只更新下次比较的起点。
struct ChapterArrival {
    private var bookID: String?
    private var revision: UUID?
    private var departure: Chapter?
    private var previous: Int?
    private var bottom = false

    mutating func sample(book: Book, page: Int, bottomVisible: Bool, previousY: CGFloat?, currentY: CGFloat,
                         zooming: Bool, zoomBouncing: Bool) -> Chapter? {
        let zoom = zooming || zoomBouncing
        // 同页重复采样不能消耗页底事件。跨页时即使偏移未变也要检查出发章是否已经失效。
        if !zoom, previousY == currentY, previous == page, bookID == book.id, revision == book.chapterRevision {
            return nil
        }
        let forward = previousY.map { currentY > $0 && !zoom } ?? false
        let end = observe(book: book, page: page, bottomVisible: bottomVisible, scrolling: previousY != nil, forward: forward)
        if zoom { departure = nil }
        return end
    }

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
        // 无效方向已越界，后续即便恢复前移也不能把刚才的跨章记为读完。
        if scrolling, !forward, departure?.pages.contains(page) == false { departure = nil }
        guard scrolling, forward, bookID == book.id, revision == book.chapterRevision,
              let previous, let chapter = departure, book.chapter(containing: page) != nil,
              page >= previous else { return nil }
        let end = chapter.pages.upperBound
        guard page >= end || (page == end - 1 && bottomVisible && (page != previous || !bottom)) else { return nil }
        departure = nil
        return chapter
    }
}
