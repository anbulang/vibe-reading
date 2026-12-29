import Foundation

enum ReaderDestination: Hashable {
    case reading, editCard(UUID), output(OrganizationRoute?)
}

extension Array where Element == ReaderDestination {
    mutating func showOutput(_ route: OrganizationRoute) {
        // 从旧章看新章、再回到旧章时复用原工作区，避免两个编辑器各自持有旧修订号。
        // 阅读页在整理存档恢复前可能先打开未带实例号的路由。两个已知但不同的实例绝不复用。
        let opening = OrganizationRoute(bookID: route.bookID, pages: route.pages, entryID: nil)
        if let index = lastIndex(of: .output(route)) ?? lastIndex(of: .output(opening)) {
            removeSubrange((index + 1)...)
        } else {
            append(.output(route))
        }
    }
}


struct OutputHome: Sendable {
    struct Row: Identifiable, Sendable {
        let route: OrganizationRoute
        let bookTitle: String
        let chapter: Chapter
        let legacy: Bool
        let isDraft: Bool
        let preview: String?
        let updatedAt: Date?
        let organizedAt: Date?
        let previouslyRecent: Bool
        let damaged: Bool
        var id: OrganizationRoute { route }
    }

    var rows: [Row] = []
    var unavailable: [String] = []
    var single: OrganizationRoute? { rows.count == 1 ? rows.first?.route : nil }

    var continuation: Row? {
        rows.filter(\.isDraft).max { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) }
    }

    var recent: Row? {
        let current = continuation?.id
        let options = rows.filter { $0.id != current && !$0.legacy && !$0.damaged }
        return options.max { a, b in
            if a.organizedAt != b.organizedAt {
                return (a.organizedAt ?? .distantPast) < (b.organizedAt ?? .distantPast)
            }
            if a.previouslyRecent != b.previouslyRecent { return b.previouslyRecent }
            if a.route.bookID != b.route.bookID { return a.route.bookID > b.route.bookID }
            return a.route.pages.lowerBound > b.route.pages.lowerBound
        }
    }
}

extension BookLibrary {
    func outputHome() throws -> OutputHome {
        var home = OutputHome()
        let catalog = try organizationCatalog { volume, archive in
            let rows = try volume.chapters.map { chapter -> OutputHome.Row in
                try Task.checkCancellation()
                let scope = OutputScope(bookID: volume.id, entryID: volume.entryID, pages: chapter.pages)
                let record = archive.record(for: chapter.pages)
                let current = try self.outputChapter(scope, in: archive)
                let output = try? self.readOutput(scope)
                let last = output?.draft ?? output?.completed.last
                return OutputHome.Row(
                    route: scope.route, bookTitle: volume.title, chapter: current ?? chapter,
                    legacy: current == nil, isDraft: output?.draft != nil, preview: last?.preview,
                    updatedAt: last?.updatedAt, organizedAt: record?.organizedAt,
                    previouslyRecent: archive.contents.recentPages == scope.pages, damaged: output == nil
                )
            }
            home.rows.append(contentsOf: rows)
        }
        home.unavailable = catalog.unavailable
        return home
    }
}
