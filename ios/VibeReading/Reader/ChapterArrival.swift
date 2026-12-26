import Foundation

/// 只把实际滚动产生的前向越界或末页露出页底视为到达。定位与布局只更新下次比较的起点。
struct ChapterArrival {
    private var bookID: String?
    private var revision: UUID?
    private var previous: Int?
    private var bottom = false

    mutating func observe(book: Book, page: Int, bottomVisible: Bool, scrolling: Bool) -> Chapter? {
        defer {
            bookID = book.id
            revision = book.chapterRevision
            previous = page
            bottom = bottomVisible
        }
        guard scrolling, bookID == book.id, revision == book.chapterRevision, let previous,
              let chapter = book.chapter(containing: previous), book.chapter(containing: page) != nil,
              page >= previous else { return nil }
        // 快速滑动只处理出发章，不逐章补齐。露出页底后仍可加标，越界时再由调度器判断版本。
        if page >= chapter.pages.upperBound { return chapter }
        guard page == chapter.pages.upperBound - 1, bottomVisible else { return nil }
        return page != previous || !bottom ? chapter : nil
    }
}
