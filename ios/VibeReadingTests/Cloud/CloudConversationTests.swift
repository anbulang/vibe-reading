import XCTest
@testable import VibeReading

@MainActor
final class CloudConversationTests: CloudPDFTestCase {
    func testInsufficientNoticeNeverMarksAnExplanation() throws {
        let book = try makeBook(lines: ["温室阈值"])
        var card = try ReadingCard(id: UUID(), source: .text(text("阈值", in: book)), highlight: .yellow)
        card.conversation.append(.assistant, text: CloudAnswer.insufficient.text, quote: "阈值")
        XCTAssertFalse(card.hasExplanation)
        XCTAssertEqual(card.displayHighlight, .yellow)
    }
}

extension CloudConversationTests {
    private func origin(_ book: Book, page: Int = 0, service: CloudService? = nil) throws -> CloudOrigin {
        let anchor = try text("阈值", in: book, page: page)
        return CloudOrigin(source: CloudSource(book: book, anchor: anchor),
                           service: service ?? CloudService(root: "https://books.invalid", credentialID: UUID()))
    }

    private func start(_ card: inout ReadingCard, _ origin: CloudOrigin, _ action: CloudAction = .explain) throws -> ExplanationRequest {
        try XCTUnwrap(card.conversation.startCloud(cardID: card.id, origin: origin, action: action))
    }

    private func finish(_ card: inout ReadingCard, _ request: ExplanationRequest, _ result: ConversationReply.Result) throws {
        var cards = ChapterCards()
        cards.insert(card)
        XCTAssertTrue(cards.receive(.init(request: request, result: result)))
        XCTAssertFalse(cards.receive(.init(request: request, result: result)), "不能重复接收")
        card = try XCTUnwrap(cards[card.id])
    }

    func testOnlyMatchingCompletedCloudTurnsEnterHistoryAndCurrentQuestionAppearsOnce() throws {
        var book = try makeBook(lines: ["温室阈值", "水位阈值"])
        let a = try origin(book)
        let b = try origin(book, page: 1, service: a.service)
        let old = try origin(book)
        book.chapterRevision = UUID()
        let revised = try origin(book, service: a.service)
        var card = ReadingCard(id: UUID(), source: .text(a.source.anchor))
        card.conversation.append(.reader, text: "本机问题", quote: "阈值")
        card.conversation.append(.assistant, text: "模拟解释", quote: "阈值")
        for (item, answer) in [(old, "旧账号"), (b, "水位"), (revised, "前一版章节"), (a, "开暖风机")] {
            let request = try start(&card, item)
            try finish(&card, request, .answer(.explanation(text: answer, sources: [item.source.anchor])))
        }
        card.conversation.draft = "早上呢？"
        let unanswered = try start(&card, a, .draft)
        try finish(&card, unanswered, .answer(.insufficient))
        card.conversation.draft = "还有条件吗？"
        let failed = try start(&card, a, .draft)
        try finish(&card, failed, .failure(.service(.offline)))
        card.conversation.abandonRetry()
        card.conversation.draft = "十二度呢？"
        let followup = try start(&card, a, .draft)
        try finish(&card, followup, .answer(.explanation(text: "不启动", sources: [a.source.anchor])))
        card.conversation.draft = "十一度呢？"
        let current = try start(&card, a, .draft)
        card.conversation.draft = "下一条草稿"
        XCTAssertEqual(current.question, "十一度呢？")
        XCTAssertEqual(card.conversation.cloudHistory(for: a), [
            CloudTurn(question: nil, answer: "开暖风机"), CloudTurn(question: "十二度呢？", answer: "不启动")
        ])
        XCTAssertEqual(card.conversation.cloudHistory(for: b), [CloudTurn(question: nil, answer: "水位")])
        XCTAssertEqual(card.conversation.cloudHistory(for: old), [CloudTurn(question: nil, answer: "旧账号")])
        XCTAssertEqual(card.conversation.cloudHistory(for: revised), [CloudTurn(question: nil, answer: "前一版章节")])
    }

    func testRetryAndInterruptedRecoveryPreserveSingleQuestionDraftAndOriginalQuote() throws {
        let book = try makeBook(lines: ["温室阈值", "水位阈值"])
        let original = try origin(book)
        let different = try origin(book, page: 1, service: original.service)
        var card = ReadingCard(id: UUID(), source: .text(original.source.anchor))
        card.conversation.draft = "  恰好等于呢？  "
        let request = try start(&card, original, .draft)
        XCTAssertEqual(request.question, "恰好等于呢？")
        XCTAssertTrue(card.conversation.draft.isEmpty)
        XCTAssertNil(card.conversation.startCloud(cardID: card.id, origin: original, action: .draft))
        card.conversation.draft = "保留草稿"
        card.source = .text(different.source.anchor)
        var cards = ChapterCards()
        cards.insert(card)
        let bytes = try JSONEncoder().encode(cards)
        cards = try JSONDecoder().decode(ChapterCards.self, from: bytes)
        cards.recoverInterruptedRequests(retaining: [request])
        XCTAssertEqual(cards[card.id]?.conversation.pendingID, request.requestID)
        cards.recoverInterruptedRequests()
        card = try XCTUnwrap(cards[card.id])
        XCTAssertTrue(card.conversation.failed)
        XCTAssertEqual(card.conversation.cloudFailure, .interrupted)
        XCTAssertNil(card.conversation.startCloud(cardID: card.id, origin: different, action: .retry))
        let retry = try start(&card, original, .retry)
        XCTAssertNotEqual(retry.requestID, request.requestID)
        XCTAssertEqual(retry.question, request.question)
        XCTAssertEqual(retry.quote, "阈值")
        try finish(&card, retry, .answer(.explanation(text: "温室未启动", sources: [original.source.anchor])))
        let chat = try JSONDecoder().decode(CardConversation.self, from: JSONEncoder().encode(card.conversation))
        XCTAssertEqual(chat.messages.filter { $0.role == .reader }.count, 1)
        XCTAssertEqual(chat.messages.last?.sources, [original.source.anchor])
        XCTAssertEqual(chat.messages.first?.cloud?.origin, original)
        XCTAssertEqual(chat.draft, "保留草稿")
        XCTAssertNil(chat.pendingID)
        XCTAssertNil(chat.cloudFailure)
    }

    func testRetryRejectsDifferentRootOrChapterAndRebindsSameRootCredentialWithoutHistory() throws {
        var book = try makeBook(lines: ["温室阈值"])
        let first = try origin(book)
        let changedKey = try origin(book)
        let changedAddress = try origin(book, service: .init(root: "https://books.invalid/v2", credentialID: UUID()))
        book.chapterRevision = UUID()
        let changedChapter = try origin(book, service: first.service)
        var card = ReadingCard(id: UUID(), source: .text(first.source.anchor))
        card.conversation.draft = "启动条件？"
        let request = try start(&card, first, .draft)
        try finish(&card, request, .failure(.service(.timeout)))
        XCTAssertNil(card.conversation.startCloud(cardID: card.id, origin: changedAddress, action: .retry))
        XCTAssertNil(card.conversation.startCloud(cardID: card.id, origin: changedChapter, action: .retry))
        let retry = try start(&card, changedKey, .retry)
        XCTAssertEqual(retry.question, "启动条件？")
        XCTAssertTrue(try XCTUnwrap(card.conversation.cloud).selectionOnly)
        try finish(&card, retry, .failure(.service(.offline)))
        _ = try start(&card, changedKey, .retry)
        XCTAssertTrue(try XCTUnwrap(card.conversation.cloud).selectionOnly)
        XCTAssertEqual(card.conversation.messages.map(\.text), ["启动条件？"])
    }

    func testMislabelledNoticesLeaveYellowCardsRetryableWithoutAddingHistory() throws {
        let target = try origin(makeBook(lines: ["温室阈值是 12 度。"]))
        let anchor = target.source.anchor
        for notice in ["正在解释，请稍候…", "请稍候…", "加载中…", "[来源 1]", "资料不足，无法回答。",
                       "本章没有足够信息，无法核实。", "【来源 1、2】请稍等…",
                       "【来源 1、来源 2】", "[来源 1, 来源 2]", "【来源 1、来源 2】 请稍候。"] {
            var card = ReadingCard(id: UUID(), source: .text(anchor), highlight: .yellow)
            let request = try start(&card, target)
            try finish(&card, request, .answer(.explanation(text: notice, sources: [anchor])))
            XCTAssertEqual(card.displayHighlight, .yellow, notice)
            XCTAssertEqual(card.conversation.cloudFailure, .service(.invalidResponse), notice)
            XCTAssertTrue(card.conversation.messages.isEmpty, notice)
            XCTAssertTrue(card.conversation.cloudHistory(for: target).isEmpty, notice)
            XCTAssertNotNil(card.conversation.startCloud(cardID: card.id, origin: target, action: .retry), notice)
        }
    }

    func testStoredCloudNoticesCannotHighlightOrBecomeFollowUpHistory() throws {
        let target = try origin(makeBook(lines: ["温室阈值是 12 度。"]))
        let anchor = target.source.anchor
        let prompt = CloudPrompt(origin: target, readerID: nil, selectionOnly: false)
        var card = ReadingCard(id: UUID(), source: .text(anchor), highlight: .yellow)
        let notices = ["正在生成…", "【来源 1】", "暂无答案。", "本章没有足够信息，无法核实。",
                       "【来源 1、来源 2】", "[来源 1, 来源 2]", "【来源 1、来源 2】 请稍候。"]
        card.conversation.cloud = prompt
        card.conversation.messages = notices.map {
            .init(role: .assistant, text: $0, cloud: prompt, sources: [anchor])
        }
        card = try JSONDecoder().decode(ReadingCard.self, from: JSONEncoder().encode(card))
        XCTAssertEqual(card.conversation.messages.map(\.text), notices)
        XCTAssertEqual(card.displayHighlight, .yellow)
        XCTAssertTrue(card.conversation.cloudHistory(for: target).isEmpty)

        let request = try start(&card, target)
        try finish(&card, request, .answer(.explanation(text: "12 ℃。", sources: [anchor])))
        XCTAssertEqual(card.displayHighlight, .aurora)
        XCTAssertEqual(card.conversation.cloudHistory(for: target), [CloudTurn(question: nil, answer: "12 ℃。")])
    }

    func testEvidenceRequiredAndManualYellowBlueOrRemovedHighlightSurvive() throws {
        let book = try makeBook(lines: ["温室阈值"])
        let target = try origin(book)
        for invalid in [CloudAnswer.explanation(text: "   ", sources: [target.source.anchor]),
                        .explanation(text: "没有根据", sources: []),
                        .explanation(text: "材料不足。[1]", sources: [target.source.anchor]), .insufficient] {
            var card = ReadingCard(id: UUID(), source: .text(target.source.anchor), highlight: .yellow)
            let request = try start(&card, target)
            try finish(&card, request, .answer(invalid))
            XCTAssertFalse(card.hasExplanation)
            XCTAssertEqual(card.displayHighlight, .yellow)
            XCTAssertTrue(card.conversation.cloudHistory(for: target).isEmpty)
            XCTAssertEqual(card.conversation.messages.count, invalid == .insufficient ? 1 : 0)
        }
        let cases: [(ReadingCard.HighlightPreference?, HighlightColor?, HighlightColor?)] = [
            (nil, .yellow, .aurora), (.manual, .yellow, .yellow), (.manual, .blue, .blue), (.removed, nil, nil)
        ]
        for (preference, base, expected) in cases {
            var card = ReadingCard(id: UUID(), source: .text(target.source.anchor), highlight: base)
            let request = try start(&card, target)
            card.highlightPreference = preference
            try finish(&card, request, .answer(.explanation(text: "受气温控制", sources: [target.source.anchor])))
            XCTAssertTrue(card.hasExplanation)
            XCTAssertEqual(card.displayHighlight, expected)
        }
    }

    func testLegacyJSONRemainsLocalAndAnUnboundDraftRequiresConfirmation() throws {
        let data = Data(#"{"messages":[{"id":"8B5E1655-117E-4ED9-869D-5E7665436596","role":"assistant","text":"本地示例"}],"draft":"留在本地","failed":false}"#.utf8)
        var chat = try JSONDecoder().decode(CardConversation.self, from: data)
        let book = try makeBook(lines: ["温室阈值"])
        let target = try origin(book)
        XCTAssertTrue(chat.cloudHistory(for: target).isEmpty)
        XCTAssertNil(chat.cloud)
        XCTAssertEqual(chat.draft, "留在本地")
        XCTAssertTrue(chat.needsDraftConfirmation(for: target))
        chat.setDraft("保留一半", authorized: target)
        XCTAssertTrue(chat.needsDraftConfirmation(for: target))
        chat.setDraft("", authorized: target)
        chat.setDraft("新问题", authorized: target)
        XCTAssertFalse(chat.needsDraftConfirmation(for: target))
        XCTAssertTrue(try chat.needsDraftConfirmation(for: origin(book)))
    }
}

extension CloudConversationTests {
    private func storedPair() throws -> (ReaderRecord, [ConversationReply]) {
        let book = try makeBook(lines: ["温室阈值", "水位阈值"])
        try FileManager.default.createDirectory(at: folder.appending(path: book.id), withIntermediateDirectories: true)
        var record = ReaderRecord(revision: 1)
        let replies = try (0...1).map { page -> ConversationReply in
            let target = try origin(book, page: page)
            var card = ReadingCard(id: UUID(), source: .text(target.source.anchor))
            let request = try start(&card, target)
            record.cards.insert(card)
            return .init(request: request, result: .answer(.explanation(text: "解释 \(page)", sources: [target.source.anchor])))
        }
        return (record, replies)
    }

    func testLateResultsMergeOnlyMatchingWaitsIntoNewestRecord() async throws {
        var (record, replies) = try storedPair()
        let a = replies[0].request, b = replies[1].request
        let store = ReaderStore(root: folder)
        _ = try await store.saveRecord(record, for: a.bookID)
        record.revision += 1
        record.position = ReadingPosition(pageIndex: 1, pagePoint: .init(x: 8, y: 21), fitRatio: 1.25)
        record.listPosition = .init(top: b.cardID, offset: 32)
        record.cards.update(a.cardID) { $0.conversation.draft = "新草稿" }
        record.cards.update(b.cardID) { $0.conversation.pendingID = UUID() }
        _ = try await store.saveRecord(record, for: a.bookID)
        try await store.mergeReply(replies[1])
        try await store.mergeReply(replies[0])
        try await store.mergeReply(replies[0])
        let value = try await store.loadRecord(a.bookID)
        let saved = try XCTUnwrap(value)
        XCTAssertEqual(saved.revision, 3)
        XCTAssertEqual(saved.position, record.position)
        XCTAssertEqual(saved.listPosition, record.listPosition)
        XCTAssertEqual(saved.cards[a.cardID]?.conversation.draft, "新草稿")
        XCTAssertEqual(saved.cards[a.cardID]?.conversation.messages.map(\.text), ["解释 0"])
        XCTAssertEqual(saved.cards[b.cardID], record.cards[b.cardID])
    }

    func testMissingBookCardAndReimportIgnoreLateResultsWithoutCreatingFiles() async throws {
        var (record, replies) = try storedPair()
        let request = replies[0].request
        let store = ReaderStore(root: folder)
        let directory = folder.appending(path: request.bookID)
        try FileManager.default.removeItem(at: directory)
        try await store.mergeReply(replies[0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await store.mergeReply(replies[0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "reader.json").path))
        record.cards.remove(request.cardID)
        _ = try await store.saveRecord(record, for: request.bookID)
        try await store.mergeReply(replies[0])
        let loaded = try await store.loadRecord(request.bookID)
        XCTAssertEqual(loaded?.revision, 1)
        XCTAssertNil(loaded?.cards[request.cardID])
        let pending = await store.hasPending
        XCTAssertFalse(pending)
    }

    func testRetryingStoragePreservesBothRepliesAndEarlierUnsavedDraft() async throws {
        var (record, replies) = try storedPair()
        let id = replies[0].request.bookID
        let blocked = folder.appending(path: "full")
        let store = ReaderStore(root: folder) { data, url in
            if FileManager.default.fileExists(atPath: blocked.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        }
        _ = try await store.saveRecord(record, for: id)
        try Data().write(to: blocked)
        record.revision += 1
        record.cards.update(replies[0].request.cardID) { $0.conversation.draft = "未落盘的草稿" }
        do { _ = try await store.saveRecord(record, for: id); XCTFail("写入应当失败") }
        catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        for reply in replies.reversed() {
            do { try await store.mergeReply(reply); XCTFail("不得报告已保存") } catch { }
        }
        let pending = try await store.hasPending(for: id)
        let unrelated = try await store.hasPending(for: "another")
        XCTAssertTrue(pending)
        XCTAssertFalse(unrelated)
        try FileManager.default.removeItem(at: blocked)
        try await store.retryPending()
        let restored = try await store.loadRecord(id)
        XCTAssertEqual(restored?.cards.items.map { $0.conversation.messages.map(\.text) }, [["解释 0"], ["解释 1"]])
        XCTAssertEqual(restored?.cards[replies[0].request.cardID]?.conversation.draft, "未落盘的草稿")
        let outstanding = await store.hasPending
        XCTAssertFalse(outstanding)
    }

    func testLateReplyWriteFailureStaysProtectedWhenAnotherWriterWins() async throws {
        var (record, replies) = try storedPair()
        let id = replies[0].request.bookID
        let other = ReaderStore(root: folder)
        _ = try await other.saveRecord(record, for: id)
        let store = ReaderStore(root: folder) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        do { try await store.mergeReply(replies[0]); XCTFail("应当保留待写快照") } catch { }
        record.revision += 1
        record.cards.update(replies[0].request.cardID) { $0.note = "其他读者修改" }
        _ = try await other.saveRecord(record, for: id)
        do { try await store.mergeReply(replies[1]); XCTFail("不得跳过未解决的版本冲突") } catch { }
        do { try await store.retryPending(); XCTFail("不能覆盖磁盘的同版本记录") }
        catch is ReaderStore.VersionConflict { }
        let loaded = try await other.loadRecord(id)
        XCTAssertEqual(loaded?.cards, record.cards)
        let protected = try await store.hasPending(for: id)
        XCTAssertTrue(protected)
    }

    func testChangedSelectionIsRejectedAfterRetrievalBeforeTransport() async throws {
        let book = try makeBook(lines: ["温室阈值"])
        let anchor = try text("阈值", in: book)
        let settings = CloudSettings { _ in XCTFail("不能发送已失效的选段"); throw CloudError.offline }
        try settings.save(root: "https://books.invalid", model: "reader", key: "synthetic")
        let grant = try settings.enable()
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        do {
            _ = try await settings.send(context: context, question: nil, history: [], authorization: grant) { false }
            XCTFail("应当阻止过期请求")
        } catch let error as CloudError {
            XCTAssertEqual(error, .invalidInput)
        }
    }
}

extension CloudConversationTests {
    func testSwitchingCredentialsLimitsRetryToBibliographyQuestionAndInitialSource() async throws {
        let book = try makeBook(lines: ["温室阈值为12度，温度低于它才启动。", "温室阈值的选择与气温有关。"])
        let target = try origin(book)
        let normal = try ChapterRetrieval.context(book: book, anchor: target.source.anchor, question: "气温？")
        XCTAssertGreaterThan(normal.sources.count, 1)
        let limited = try await CloudLookup().context(book: book, source: target.source, question: "气温？", selectionOnly: true)
        XCTAssertEqual(limited.sources, [target.source.anchor])
        XCTAssertEqual(limited.title, "实验手册")
        XCTAssertEqual(limited.author, "Lin")
        XCTAssertEqual(limited.chapter, "控制")
    }
}

extension CloudConversationTests {
    func testInterruptedRecoveryDoesNotTrustATokenBelongingToAnotherCardOrBook() throws {
        let book = try makeBook(lines: ["温室阈值", "水位阈值"])
        let target = try origin(book)
        var card = ReadingCard(id: UUID(), source: .text(target.source.anchor))
        let request = try start(&card, target)
        var cards = ChapterCards()
        cards.insert(card)
        let other = try cards.upsert(text("阈值", in: book, page: 1), action: .mark(.yellow))
        cards.update(other) { $0.conversation.pendingID = request.requestID }
        var duplicate = card
        duplicate.source = .text(.init(page: .init(bookID: "other", index: 0), ranges: target.source.anchor.ranges,
                                      rects: target.source.anchor.rects, quote: "阈值", needsReview: false))
        var otherBook = ChapterCards()
        otherBook.insert(duplicate)
        cards.recoverInterruptedRequests(retaining: [request])
        otherBook.recoverInterruptedRequests(retaining: [request])
        XCTAssertEqual(cards[card.id]?.conversation.pendingID, request.requestID)
        XCTAssertTrue(cards[other]?.conversation.failed == true)
        XCTAssertTrue(otherBook[card.id]?.conversation.failed == true)
    }

    func testRevocationInvalidatesHeldCloudReplyWithoutDiscardingOfflineWork() throws {
        let requests = ConversationRequests()
        requests.beginTransition()
        let cloud = ExplanationRequest(bookID: "A", cardID: UUID(), requestID: UUID(), quote: "引文", question: nil)
        let local = ExplanationRequest(bookID: "B", cardID: UUID(), requestID: UUID(), quote: "本地", question: nil)
        XCTAssertTrue(requests.holdIfNeeded(.init(request: cloud, result: .answer(.insufficient))))
        XCTAssertTrue(requests.holdIfNeeded(.init(request: local, result: .local("模拟"))))
        XCTAssertEqual(requests.revokeCloud().map(\.requestID), [cloud.requestID])
        let remaining = requests.endTransition()
        XCTAssertEqual(remaining.map(\.request.requestID), [local.requestID])
    }

    func testEditingAnAuthorizedDraftWhileDisabledRequiresConfirmationAfterReenabling() throws {
        let target = try origin(makeBook(lines: ["温室阈值"]))
        var chat = CardConversation()
        chat.setDraft("已有问题", authorized: target)
        chat.setDraft("已有问题和仅在本机添加的文字", authorized: nil)
        XCTAssertTrue(chat.needsDraftConfirmation(for: target))
    }
}

extension CloudConversationTests {
    func testOffBookCheckReloadsOnlyTheRequestedCardOnEveryRead() async throws {
        var (record, replies) = try storedPair()
        let request = replies[0].request
        let store = ReaderStore(root: folder)
        _ = try await store.saveRecord(record, for: request.bookID)
        let lookup = CloudLookup()
        let first = try await lookup.storedCard(store, request)
        XCTAssertEqual(first?.id, request.cardID)
        XCTAssertEqual(first?.conversation.pendingID, request.requestID)
        record.cards.remove(request.cardID)
        record.revision += 1
        _ = try await store.saveRecord(record, for: request.bookID)
        let deleted = try await lookup.storedCard(store, request)
        XCTAssertNil(deleted)
    }
}

extension CloudConversationTests {
    func testValidationRechecksAcrossACompletedRoundTripInsteadOfAcceptingStaleApproval() async {
        let requests = ConversationRequests()
        var reads = 0
        let accepted = await requests.validateBeforeSend {
            reads += 1
            guard reads == 1 else { return false }
            requests.beginTransition()
            _ = requests.endTransition()
            requests.beginTransition()
            _ = requests.endTransition()
            return true
        }
        XCTAssertFalse(accepted)
        XCTAssertEqual(reads, 2)
    }

    func testCancellingDuringValidationCannotApproveAnOldRead() async {
        let requests = ConversationRequests()
        let reading = expectation(description: "等待存档")
        let gate = AsyncStream<Void>.makeStream()
        let authorization = Task {
            await requests.validateBeforeSend {
                reading.fulfill()
                for await _ in gate.stream { break }
                return true
            }
        }
        await fulfillment(of: [reading], timeout: 3)
        authorization.cancel()
        gate.continuation.finish()
        let accepted = await authorization.value
        XCTAssertFalse(accepted)
    }
}
