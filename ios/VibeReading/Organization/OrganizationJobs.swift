import Foundation

extension OrganizationArchive.Origin {
    /// 人工调整或另一章提交会更新存档 revision，但不会改变这次导入或分章的身份。
    func sameImport(_ other: Self) -> Bool {
        !chapterLoadFailed && !other.chapterLoadFailed && entryID == other.entryID
            && (entryID != nil || source == other.source)
            && chapterRevision == other.chapterRevision && session == other.session
    }

    func matchesSource(_ other: Self) -> Bool {
        source == other.source && sameImport(other)
    }
}

extension BookLibrary {
    // 只在书库队列内合并短事务。读取最新磁盘快照、核对来源、提交并重读之间没有挂起点。
    func checkedOrganization(for book: Book, origin: OrganizationArchive.Origin) throws -> OrganizationArchive {
        let disk = try organizationArchive(for: book.id)
        guard disk.origin.matchesSource(origin), disk.origin.chapterRevision == book.chapterRevision,
              try isCurrent(book), try knownTitle(for: book.id) == book.title
        else { throw OrganizationStoreError.outdated }
        return disk
    }

    func beginOrganization(for book: Book, origin: OrganizationArchive.Origin,
                           materials: ChapterMaterials, version: String, automatic: Bool,
                           send: Bool, makeRecent: Bool) throws -> (OrganizationArchive, OrganizationArchive.Attempt?) {
        var disk = try checkedOrganization(for: book, origin: origin)
        let previous = disk
        let attempt = disk.begin(materials, version: version, for: book, automatic: automatic,
                                 send: send, makeRecent: makeRecent)
        guard disk != previous else { return (disk, nil) }
        try saveOrganization(disk, for: book)
        return (try checkedOrganization(for: book, origin: origin), attempt)
    }

    func finishOrganization(for book: Book, origin: OrganizationArchive.Origin,
                            attempt: OrganizationArchive.Attempt, result: OrganizationCloud.Result) throws -> OrganizationArchive {
        var disk = try checkedOrganization(for: book, origin: origin)
        guard disk.finish(attempt, items: result.items, partial: result.partial, relations: result.relations)
        else { throw OrganizationStoreError.outdated }
        try saveOrganization(disk, for: book)
        return try checkedOrganization(for: book, origin: origin)
    }

    // 换书后只收尾原任务。重导、删书、同章新任务或拆章都不能用旧快照改写。
    func interruptOrganization(for book: Book, origin: OrganizationArchive.Origin,
                               attempt: OrganizationArchive.Attempt) throws -> OrganizationArchive {
        var disk = try organizationArchive(for: book.id)
        // 同一书目下副本被原子替换，即便摘要一致也拒收旧结果。只允许精确匹配的任务转为重试。
        guard disk.origin.sameImport(origin), disk.fail(attempt) else { return disk }
        try saveOrganization(disk, for: book)
        return try organizationArchive(for: book.id)
    }
}
