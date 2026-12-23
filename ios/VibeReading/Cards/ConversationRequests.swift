import Foundation

/// 保持检索和网络在同一可取消任务里。PDFKit 的同步工作在并发执行器执行。
struct CloudLookup: Sendable {
    let retrieve: @Sendable (Book, TextAnchor, String?, Bool) throws -> ChapterContext
    var storedCard: @Sendable (ReaderStore, ExplanationRequest) async throws -> ReadingCard? = { store, request in
        try await store.loadRecord(request.bookID)?.cards[request.cardID]
    }

    init(retrieve: @escaping @Sendable (Book, TextAnchor, String?, Bool) throws -> ChapterContext = ChapterRetrieval.context) {
        self.retrieve = retrieve
    }

    @concurrent
    func context(book: Book, source: CloudSource, question: String?, selectionOnly: Bool) async throws -> ChapterContext {
        try Task.checkCancellation()
        guard source == CloudSource(book: book, anchor: source.anchor) else { throw RetrievalError.sourceChanged }
        let context = try retrieve(book, source.anchor, question, !selectionOnly)
        try Task.checkCancellation()
        guard context.sources.first == source.anchor, !selectionOnly || context.sources.count == 1 else {
            throw RetrievalError.sourceChanged
        }
        return context
    }
}

/// 在途任务只属于当前进程。切书或删除期间的回调暂存到书库确定最终归属后再处理。
@MainActor
final class ConversationRequests {
    private struct Work {
        let request: ExplanationRequest
        let cloud: Bool
        let task: Task<Void, Never>
    }
    private var active: [UUID: Work] = [:]
    private var held: [UUID: ConversationReply] = [:]
    private var changingBook = false
    private var transitionID = UUID()
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var writer: Task<Void, Never>?

    var activeRequests: [ExplanationRequest] { active.values.map(\.request) + held.values.map(\.request) }

    func start(_ request: ExplanationRequest, cloud: Bool,
               operation: @escaping @MainActor () async -> ConversationReply.Result,
               deliver: @escaping @MainActor (ConversationReply) -> Void) {
        let task = Task { [weak self] in
            let result = await operation()
            guard self?.active.removeValue(forKey: request.requestID) != nil else { return }
            deliver(ConversationReply(request: request, result: result))
        }
        active[request.requestID] = Work(request: request, cloud: cloud, task: task)
    }

    func invalidate(where removed: (ExplanationRequest) -> Bool) {
        for (id, work) in active where removed(work.request) {
            active.removeValue(forKey: id)?.task.cancel()
        }
        held = held.filter { !removed($0.value.request) }
    }

    func revokeCloud() -> [ExplanationRequest] {
        var requests = active.values.filter(\.cloud).map(\.request)
        for request in requests { active.removeValue(forKey: request.requestID)?.task.cancel() }
        for (id, reply) in held {
            if case .local = reply.result { continue }
            requests.append(reply.request)
            held[id] = nil
        }
        return requests
    }

    func beginTransition() {
        transitionID = UUID()
        changingBook = true
    }

    func holdIfNeeded(_ reply: ConversationReply) -> Bool {
        guard changingBook else { return false }
        held[reply.request.requestID] = reply
        return true
    }

    func endTransition() -> [ConversationReply] {
        changingBook = false
        let replies = Array(held.values)
        held.removeAll()
        for continuation in waiting { continuation.resume() }
        waiting.removeAll()
        return replies
    }

    /// 读存档的等待期间可能切回原书，甚至改选后又离开。只重做本地核验，传输始终在循环外。
    func validateBeforeSend(_ validate: @MainActor () async -> Bool) async -> Bool {
        while !Task.isCancelled {
            if changingBook {
                await withCheckedContinuation { waiting.append($0) }
                continue
            }
            let before = transitionID
            let valid = await validate()
            if transitionID == before { return valid && !Task.isCancelled }
        }
        return false
    }

    /// 新的切书和删书会先等之前的离书写入结束，避免在一次读取后又写回过期记录。
    func write(_ reply: ConversationReply, to store: ReaderStore, onFailure: @escaping @MainActor () -> Void) {
        writer = Task { [writer] in
            await writer?.value
            do { try await store.mergeReply(reply) }
            catch { onFailure() }
        }
    }

    func flush() async { await writer?.value }
}
