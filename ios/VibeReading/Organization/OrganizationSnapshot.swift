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

enum ChapterMapSaveResult: Equatable, Sendable {
    case saved, savedAwaitingRead
}

/// 每次读取都有独立身份，只有最后发起的读取可以改变当前快照。
struct OrganizationOutputState {
    private(set) var snapshot: OrganizationSnapshot?
    private(set) var generation = UUID()
    private(set) var failed = false
    private(set) var mapAwaitingRead = false
    var showWarning = false
    private var pending: UUID?
    // 切换版次失败必须清空显示快照，草稿的书章身份仍须留给下次成功读取核对。
    private var inkScope: (bookID: String, pages: Range<Int>, origin: OrganizationArchive.Origin)?
    private var verifiedInk: [String: InkIdentity] = [:]
    private var corrections: [String: InkDraft] = [:]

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
        if !matchesInkScope(value.review) { corrections.removeAll() }
        inkScope = (value.review.book.id, value.review.pages, value.review.archive.origin)
        verifiedInk.removeAll()
        mapAwaitingRead = false
        snapshot = value
        generation = token
    }

    mutating func fail(_ token: UUID, previous: Bool) {
        guard pending == token else { return }
        pending = nil
        verifiedInk.removeAll()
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

    // 同一代保存先让旧操作和在途读取失效，再请求新快照。迟到的结果不改变已经切换的页面。
    mutating func mapDidSave(_ result: ChapterMapSaveResult, from token: UUID) -> Bool {
        guard generation == token, !mapAwaitingRead, snapshot?.editable == true else { return false }
        mapAwaitingRead = true
        pending = nil
        if result == .savedAwaitingRead {
            let failedRead = begin()
            fail(failedRead, previous: false)
        }
        return true
    }

    func canPersist(_ token: UUID) -> Bool {
        !mapAwaitingRead && pending == nil && generation == token && snapshot?.readOnly == false
    }
}

extension OrganizationOutputState {
    /// 与 ChapterInk.revalidatedCopy 一致，重新扫描会生成新副本 UUID，原页笔迹身份才是依据。
    fileprivate struct InkIdentity: Equatable {
        let id: String
        let page: PageKey
        let revision: UInt64
        let strokeIDs: [String]
        let geometry: PageGeometry
        let region: CGRect

        init(_ candidate: InkCandidate) {
            id = candidate.id
            page = candidate.page
            revision = candidate.revision
            strokeIDs = candidate.strokeIDs
            geometry = candidate.copy.geometry
            region = candidate.copy.region
        }
    }

    struct InkDraft: Identifiable {
        fileprivate let identity: InkIdentity
        let text: String
        var id: String { identity.id }
        var page: PageKey { identity.page }
    }

    /// 临时文字只由当前输出页持有，不写入阅读存档或整理输入。
    var retainedInkDrafts: [InkDraft] {
        corrections.values.sorted { ($0.page.index, $0.id) < ($1.page.index, $1.id) }
    }

    mutating func receiveInk(_ candidates: [InkCandidate], for token: UUID) {
        guard canPersist(token), let snapshot, snapshot.editable else { return }
        var identities: [String: InkIdentity] = [:]
        for candidate in candidates where candidate.page.bookID == snapshot.review.book.id
            && snapshot.review.pages.contains(candidate.page.index) {
            identities[candidate.id] = InkIdentity(candidate)
        }
        verifiedInk = identities
        corrections = corrections.filter { identities[$0.key] == $0.value.identity }
    }

    mutating func correctInk(_ text: String, candidate: InkCandidate, for token: UUID) {
        guard canPersist(token), snapshot?.editable == true,
              let identity = verifiedInk[candidate.id], identity == InkIdentity(candidate) else { return }
        corrections[candidate.id] = InkDraft(identity: identity, text: text)
    }

    func inkCorrection(for candidate: InkCandidate) -> String? {
        guard verifiedInk[candidate.id] == InkIdentity(candidate) else { return nil }
        return corrections[candidate.id]?.text
    }

    private func matchesInkScope(_ review: OrganizationReview) -> Bool {
        guard let inkScope else { return false }
        return inkScope.bookID == review.book.id && inkScope.pages == review.pages
            && inkScope.origin.matchesSource(review.archive.origin)
    }

    mutating func finishInk(_ candidate: InkCandidate, in review: OrganizationReview) {
        guard matchesInkScope(review) else { return }
        let identity = InkIdentity(candidate)
        if corrections[candidate.id]?.identity == identity { corrections[candidate.id] = nil }
        if verifiedInk[candidate.id] == identity { verifiedInk[candidate.id] = nil }
    }
}
