extension ReaderSession {
    /// 阅读事件与用户明确重整共用入口，始终保留触发章，后续翻页不改变任务归属。
    @discardableResult
    func organize(_ chapter: Chapter, manual: Bool) -> Task<Void, Never>? {
        guard !busy, !readOnly, !chapterSaving, book?.chapterLoadFailed == false else { return nil }
        return organization.organize(chapter, manual: manual)
    }
}
