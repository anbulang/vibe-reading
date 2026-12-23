import Foundation

/// 仅在当前界面持有。确认时重建并比对，不能把已展示的同意用到新账号、选段或草稿。
struct CloudConfirmation: Identifiable, Equatable {
    let id: UUID
    let cardID: UUID
    let action: CloudAction
    let bookTitle: String
    let source: CloudSource
    let selected: TextAnchor
    let root: String
    let model: String
    let service: CloudService?
    let authorization: CloudAuthorization?
    // 首次尚未选择与明确仅本机时都没有授权令牌，仍需区分两次选择。
    let localOnly: Bool
    let question: String?
    let selectionOnly: Bool
    let canUseLocal: Bool
}

enum CloudRetryState { case ready, confirm, enable, restart }

extension ReaderSession {
    /// 从首次配置返回时只更新接收方。不能重放「解释」或替换读者正在确认的内容。
    func refreshCloudConfirmation(_ prompt: CloudConfirmation) {
        guard cloudConfirmation == prompt, prompt.action == .explain else { return }
        guard cloudSettings.authorization == nil,
              let updated = cloudPrompt(for: prompt.cardID, action: .explain, id: prompt.id),
              updated.source == prompt.source, updated.bookTitle == prompt.bookTitle else {
            cloudConfirmation = nil
            return
        }
        cloudConfirmation = updated
    }

    func requestCloudExplanation(cardID id: UUID) {
        guard let prompt = cloudPrompt(for: id, action: .explain) else { return }
        if let grant = cloudSettings.authorization { startCloudReply(prompt, grant: grant) }
        else { cloudConfirmation = prompt }
    }

    func useLocalOnly(_ prompt: CloudConfirmation) throws {
        guard prompt.canUseLocal, stillCurrent(prompt) else { throw CloudError.invalidInput }
        try cloudSettings.disable()
        cloudConfirmation = nil
        startLocalReply(for: prompt.cardID, question: nil)
    }

    func confirmCloud(_ prompt: CloudConfirmation) throws {
        guard stillCurrent(prompt) else { throw CloudError.invalidInput }
        let grant: CloudAuthorization
        if prompt.action == .explain { grant = try cloudSettings.enable() }
        else if let current = cloudSettings.authorization { grant = current }
        else { throw CloudError.disabled }
        startCloudReply(prompt, grant: grant)
    }

    func authorizedDraftOrigin(cardID id: UUID) -> CloudOrigin? {
        guard let book, let card = record.cards[id], let anchor = card.source.text,
              let service = cloudSettings.authorization?.service,
              card.conversation.cloud?.origin.service == service else { return nil }
        return .init(source: CloudSource(book: book, anchor: anchor), service: service)
    }

    func requestCloudFollowUp(cardID id: UUID) {
        guard let chat = record.cards[id]?.conversation else { return }
        guard let grant = cloudSettings.authorization else {
            if chat.cloud == nil { requestCloudExplanation(cardID: id) }
            else { notice(CloudError.disabled.message) }
            return
        }
        if let previous = chat.cloud, previous.origin.service.root != grant.service.root {
            notice("服务地址已更换，请先用 AI 重新解释这段。")
            return
        }
        guard let prompt = cloudPrompt(for: id, action: .draft) else { return }
        let origin = CloudOrigin(source: prompt.source, service: grant.service)
        if chat.needsDraftConfirmation(for: origin) { cloudConfirmation = prompt }
        else { startCloudReply(prompt, grant: grant) }
    }

    func cloudRetryState(cardID id: UUID) -> CloudRetryState {
        guard let book, let card = record.cards[id], let anchor = card.source.text,
              let cloud = card.conversation.cloud, card.conversation.failed,
              cloud.origin.service.root == cloudSettings.root,
              cloud.origin.source == CloudSource(book: book, anchor: cloud.origin.source.anchor),
              card.conversation.cloudFailure != .sourceChanged, card.conversation.cloudFailure != .selectionTooLong
        else { return .restart }
        guard let grant = cloudSettings.authorization else { return .enable }
        return grant.service == cloud.origin.service && anchor == cloud.origin.source.anchor ? .ready : .confirm
    }

    func requestCloudRetry(cardID id: UUID) {
        switch cloudRetryState(cardID: id) {
        case .restart:
            notice("服务地址、选段或章节已变化，请用 AI 重新解释这段。")
        case .enable:
            notice(CloudError.disabled.message)
        case .confirm:
            cloudConfirmation = cloudPrompt(for: id, action: .retry)
        case .ready:
            guard let prompt = cloudPrompt(for: id, action: .retry), let grant = cloudSettings.authorization else { return }
            startCloudReply(prompt, grant: grant)
        }
    }

    func revokeCloudRequests() {
        cloudConfirmation = nil
        for request in conversationRequests.revokeCloud() {
            deliver(.init(request: request, result: .failure(.service(.disabled))))
        }
    }

    private func stillCurrent(_ prompt: CloudConfirmation) -> Bool {
        cloudConfirmation == prompt && cloudPrompt(for: prompt.cardID, action: prompt.action, id: prompt.id) == prompt
    }

    private func cloudPrompt(for cardID: UUID, action: CloudAction, id: UUID = UUID()) -> CloudConfirmation? {
        guard !readOnly, !busy, !chapterSaving, activeCardID == cardID, let book,
              let card = record.cards[cardID], let anchor = card.source.text, anchor.page.bookID == book.id,
              card.conversation.pendingID == nil else { return nil }
        let chat = card.conversation
        var source = CloudSource(book: book, anchor: anchor)
        var question: String?
        var selectionOnly = false
        switch action {
        case .explain: break
        case .draft:
            guard !chat.failed, !chat.draft.libraryNameKey.isEmpty else { return nil }
            question = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        case .retry:
            guard let previous = chat.cloud, cloudRetryState(cardID: cardID) != .restart else { return nil }
            source = previous.origin.source
            selectionOnly = previous.selectionOnly || previous.origin.service != cloudSettings.service
            if let readerID = previous.readerID {
                guard let last = chat.messages.last, last.role == .reader, last.id == readerID else { return nil }
                question = last.text
            }
        }
        guard source.anchor.valid, !source.anchor.needsReview, source.anchor.page.bookID == book.id,
              source.anchor.page.index < book.pageCount else {
            notice("请先在原文核对并重新选择文字。")
            return nil
        }
        return CloudConfirmation(id: id, cardID: cardID, action: action, bookTitle: book.title, source: source,
                                 selected: anchor, root: cloudSettings.root, model: cloudSettings.model,
                                 service: cloudSettings.service, authorization: cloudSettings.authorization,
                                 localOnly: cloudSettings.localOnly, question: question, selectionOnly: selectionOnly,
                                 canUseLocal: chat.cloud == nil && chat.messages.isEmpty && action == .explain)
    }

    private func startCloudReply(_ prompt: CloudConfirmation, grant: CloudAuthorization) {
        let id = prompt.cardID
        let origin = CloudOrigin(source: prompt.source, service: grant.service)
        guard let book, cloudSettings.authorization == grant, grant.service == prompt.service,
              var chat = record.cards[id]?.conversation,
              let request = chat.startCloud(cardID: id, origin: origin, action: prompt.action) else { return }
        let history = prompt.selectionOnly || prompt.action == .explain ? [] : chat.cloudHistory(for: origin)
        cloudConfirmation = nil
        record.cards.update(id) { $0.conversation = chat }
        changed(immediate: true)
        conversationRequests.start(request, cloud: true) { [weak self, lookup, cloudSettings] in
            do {
                guard cloudSettings.authorization == grant else { throw CloudError.disabled }
                let context = try await lookup.context(book: book, source: prompt.source, question: request.question,
                                                       selectionOnly: prompt.selectionOnly)
                let answer = try await cloudSettings.send(context: context, question: request.question,
                                                          history: history, authorization: grant) { [weak self] in
                    guard let self else { return false }
                    return await self.conversationRequests.validateBeforeSend {
                        await self.matchesSource(request, prompt: prompt, original: book, origin: origin)
                    }
                }
                return .answer(answer)
            } catch RetrievalError.selectionTooLong { return .failure(.selectionTooLong) }
            catch RetrievalError.sourceChanged, CloudError.invalidInput { return .failure(.sourceChanged) }
            catch let error as CloudError { return .failure(.service(error)) }
            catch is CancellationError { return .failure(.interrupted) }
            catch { return .failure(.sourceChanged) }
        } deliver: { [weak self] in self?.deliver($0) }
    }

    /// 发出前核对当时选中位置与获准使用的位置。只有明确确认旧选段时二者才会不同。
    private func matchesSource(_ request: ExplanationRequest, prompt: CloudConfirmation,
                               original: Book, origin: CloudOrigin) async -> Bool {
        let latest: Book
        let card: ReadingCard?
        if let book, book.id == request.bookID {
            guard !readOnly, !chapterSaving else { return false }
            latest = book
            card = record.cards[request.cardID]
        } else {
            guard let saved = try? await lookup.storedCard(store, request),
                  let title = try? await library.knownTitle(for: request.bookID), title == original.title else { return false }
            latest = await library.restoringChapters(in: original)
            card = saved
        }
        return latest.title == prompt.bookTitle && card?.source.text == prompt.selected &&
            CloudSource(book: latest, anchor: prompt.source.anchor) == prompt.source &&
            card?.conversation.pendingID == request.requestID && card?.conversation.cloud?.origin == origin
    }
}
