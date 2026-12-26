import Foundation

struct OrganizationSnapshot {
    let review: OrganizationReview
    let cards: ChapterCards
    let sections: [ChapterMaterials.Section]
    let active: Bool
    let recordUnavailable: Bool
    let outdated: Bool
    let suggestionsCurrent: Bool
    var isLastRead = false

    var readOnly: Bool { isLastRead || recordUnavailable || review.archive.isReadOnly }
    var editable: Bool { active && !readOnly && review.canEdit }
    var canOrganize: Bool { active && !readOnly && !review.previous && review.chapter != nil }

    func chapterMap(supplements: Bool) -> ChapterMap {
        ChapterMap(review: review, sections: sections, cards: cards, edits: review.mapEdits,
                   supplements: supplements, current: suggestionsCurrent, writable: active && !readOnly)
    }
}

/// 每次读取都有独立身份，只有最后发起的读取可以改变当前快照。
struct OrganizationOutputState {
    private(set) var snapshot: OrganizationSnapshot?
    private(set) var generation = UUID()
    private(set) var failed = false
    var showWarning = false
    private var pending: UUID?

    mutating func begin() -> UUID {
        let token = UUID()
        pending = token
        failed = false
        showWarning = false
        return token
    }

    mutating func receive(_ value: OrganizationSnapshot, for token: UUID) {
        guard pending == token else { return }
        pending = nil
        snapshot = value
        generation = token
    }

    mutating func fail(_ token: UUID, previous: Bool) {
        guard pending == token else { return }
        pending = nil
        if snapshot?.review.previous == previous {
            // 令可写画布和旧保存回调同时失效，保留所见材料，不放宽原书核验。
            snapshot?.isLastRead = true
            generation = token
            showWarning = true
        } else {
            snapshot = nil
            failed = true
        }
    }

    func canPersist(_ token: UUID) -> Bool {
        pending == nil && generation == token && snapshot?.readOnly == false
    }
}
