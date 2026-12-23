import XCTest
import PencilKit
@testable import VibeReading

/// 不访问设备配置或服务。只截取本次自制样书的请求体，不保留请求头。
@MainActor
private final class SessionTransport {
    var bodies: [String] = []
    private var replies: [Int: CheckedContinuation<(Data, Int), Error>] = [:]

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let index = bodies.count
        bodies.append(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self))
        return try await withCheckedThrowingContinuation { replies[index] = $0 }
    }

    func answer(_ index: Int, _ text: String, sources: [Int] = [1]) throws {
        let value = try JSONSerialization.data(withJSONObject: [
            "type": sources.isEmpty ? "insufficient" : "explanation", "text": text, "sources": sources
        ])
        let body = try JSONSerialization.data(withJSONObject: [
            "choices": [["finish_reason": "stop", "message": ["role": "assistant", "content": String(decoding: value, as: UTF8.self)]]]
        ])
        try XCTUnwrap(replies.removeValue(forKey: index)).resume(returning: (body, 200))
    }

    func fail(_ index: Int) throws {
        try XCTUnwrap(replies.removeValue(forKey: index)).resume(throwing: URLError(.timedOut))
    }

    func finish() {
        for reply in replies.values { reply.resume(throwing: CancellationError()) }
        replies.removeAll()
    }
}

@MainActor
final class CloudSessionTests: CloudPDFTestCase {
    private let wire = SessionTransport()
    private var root: URL { folder.appending(path: "Books") }
    private let address = "https://books.invalid/v2"

    private func session(enabled: Bool = true, lookup: CloudLookup = .init(),
                         writer: @escaping ReaderStore.Write = AtomicFiles.write) async throws -> (ReaderSession, Book, UUID, UUID) {
        let sample = try makeBook(lines: [
            "温室夜间保温。暖风机的启动阈值是12度，气温低于它才启动。",
            "水箱防溢 ONLY-B。水位超过阈值才报警，这条线设在80厘米。", "水箱于2018年安装。"
        ])
        addTeardownBlock { [wire] in await wire.finish() }
        let settings = CloudSettings(transport: wire.send)
        try settings.save(root: address, model: "reader", key: "synthetic-A")
        if enabled { try settings.enable() }
        let reader = ReaderSession(root: root, cloudSettings: settings, lookup: lookup, writer: writer)
        try await reader.open(.file(sample.url))
        let book = try XCTUnwrap(reader.book)
        var chapters = ChapterDraft(book: book)
        try chapters.apply(.update(title: "控制", firstPage: 1), at: 0)
        try chapters.apply(.split(title: "附录", firstPage: 3), at: 0)
        try await reader.saveChapters(chapters)
        let a = try XCTUnwrap(reader.apply(.mark(.yellow), to: text("阈值", in: sample)))
        let b = try XCTUnwrap(reader.apply(.mark(.blue), to: text("阈值", in: sample, page: 1)))
        return (reader, sample, a, b)
    }

    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CocoaError(.fileReadUnknown)
    }

    private func waitForReply(_ reader: ReaderSession, _ id: UUID) async throws {
        try await eventually { reader.record.cards[id]?.conversation.pendingID == nil }
    }

    private func attachment(_ key: PageKey) throws -> InkAttachment {
        let points = [20, 40, 60].map { x in
            PKStrokePoint(location: CGPoint(x: x, y: 34), timeOffset: Double(x) / 100, size: .init(width: 3, height: 3),
                          opacity: 1, force: 0.5, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: .init(.pencil, color: .blue), path: .init(controlPoints: points, creationDate: .now))
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 700, height: 800), rotation: 0)
        return try InkAttachment.copy(from: PKDrawing(strokes: [stroke]), indices: [0], page: key, geometry: geometry)
    }

    func testFirstConsentAndDraftCannotFollowAChangedServiceAnchorOrChapter() async throws {
        let (reader, sample, a, _) = try await session(enabled: false)
        reader.openExplanation(cardID: a)
        let first = try XCTUnwrap(reader.cloudConfirmation)
        XCTAssertTrue(first.canUseLocal)
        XCTAssertNil(reader.record.cards[a]?.conversation.pendingID)
        try reader.cloudSettings.save(root: address, model: "reader", key: "synthetic-B")
        XCTAssertThrowsError(try reader.confirmCloud(first))
        XCTAssertNil(reader.cloudSettings.authorization)
        reader.requestCloudExplanation(cardID: a)
        let second = try XCTUnwrap(reader.cloudConfirmation)
        XCTAssertTrue(reader.adjustHighlight(a, to: try text("暖风机", in: sample)))
        XCTAssertThrowsError(try reader.confirmCloud(second))
        reader.requestCloudExplanation(cardID: a)
        let third = try XCTUnwrap(reader.cloudConfirmation)
        var chapters = ChapterDraft(book: try XCTUnwrap(reader.book))
        try chapters.apply(.update(title: "修订", firstPage: 1), at: 0)
        try await reader.saveChapters(chapters)
        XCTAssertThrowsError(try reader.confirmCloud(third))
        XCTAssertTrue(wire.bodies.isEmpty)
        reader.requestCloudExplanation(cardID: a)
        try reader.confirmCloud(XCTUnwrap(reader.cloudConfirmation))
        try await eventually { self.wire.bodies.count == 1 }
        XCTAssertTrue(wire.bodies[0].contains("修订"))
        try wire.answer(0, "温室设备")
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.displayHighlight, .aurora)
        await reader.flush()
    }

    func testRenameInReadingSessionUsesCurrentTitleWithoutCompletingShortChapter() async throws {
        let sample = try makeBook(lines: ["连接需要三次握手。\n网络基础"])
        let file = folder.appending(path: "网络基础.pdf")
        try FileManager.default.copyItem(at: sample.url, to: file)
        addTeardownBlock { [wire] in await wire.finish() }
        let settings = CloudSettings(transport: wire.send)
        try settings.save(root: address, model: "reader", key: "synthetic-A")
        try settings.enable()
        let reader = ReaderSession(root: root, cloudSettings: settings)
        try await reader.open(.file(file))
        var draft = ChapterDraft(book: try XCTUnwrap(reader.book))
        try draft.apply(.update(title: "建立连接", firstPage: 1), at: 0)
        try await reader.saveChapters(draft)
        let id = try XCTUnwrap(reader.apply(.mark(.yellow), to: text("握手", in: sample)))
        let shelf = try await reader.library.shelf()
        _ = try await reader.renameBook(XCTUnwrap(shelf.first), to: "网络手册")
        XCTAssertTrue(wire.bodies.isEmpty)
        reader.openExplanation(cardID: id)
        try await eventually { self.wire.bodies.count == 1 }
        let body = wire.bodies[0]
        XCTAssertTrue(body.contains("网络手册"))
        XCTAssertTrue(body.contains("建立连接"))
        XCTAssertTrue(body.contains("握手"))
        XCTAssertFalse(body.contains("网络基础"))
        XCTAssertFalse(body.contains("连接需要三次握手"))
        try wire.answer(0, "无法核实", sources: [])
        try await waitForReply(reader, id)
        await reader.flush()
    }

    func testReopeningSameHighlightFromCitationRestoresConversationWithoutResending() async throws {
        let (reader, _, id, _) = try await session()
        reader.openExplanation(cardID: id)
        try await eventually { self.wire.bodies.count == 1 }
        try wire.answer(0, "暖风机的启动条件。")
        try await waitForReply(reader, id)
        reader.setDraft("这条草稿先留着", cardID: id)
        let original = try XCTUnwrap(reader.record.cards[id]?.source.text)
        let saved = try XCTUnwrap(reader.record.cards[id]?.conversation)
        XCTAssertEqual(saved.messages.map(\.text), ["暖风机的启动条件。"])
        XCTAssertEqual(saved.draft, "这条草稿先留着")

        reader.viewingCitation = true
        XCTAssertEqual(reader.apply(.explain, to: original), id)
        XCTAssertFalse(reader.viewingCitation, "再次解释原选段应显示原对话")
        XCTAssertTrue(reader.showsSidebar)
        XCTAssertEqual(reader.sidebar, .conversation(id))
        XCTAssertEqual(reader.record.cards[id]?.conversation, saved)

        reader.viewingCitation = true
        reader.focusMark(id, existing: false)
        XCTAssertTrue(reader.viewingCitation, "只标记时保留原有侧栏开合")
        reader.focusMark(id, existing: true)
        XCTAssertFalse(reader.viewingCitation, "直接轻点已有高亮也应显示当前对话")
        XCTAssertTrue(reader.showsSidebar)
        XCTAssertEqual(reader.sidebar, .conversation(id))
        XCTAssertEqual(reader.record.cards[id]?.conversation, saved)
        await reader.flush()
        XCTAssertEqual(wire.bodies.count, 1)
    }

    func testReopeningCancelledChoiceWithOnlyADraftDoesNotSend() async throws {
        try await checkDraftResume(restart: false, clear: false)
    }

    func testReopeningRestoredDraftFromTheSelectionDoesNotSend() async throws {
        try await checkDraftResume(restart: true, clear: false)
    }

    func testReopeningClearedDraftAfterRestartDoesNotSend() async throws {
        try await checkDraftResume(restart: true, clear: true)
    }

    private func checkDraftResume(restart: Bool, clear: Bool) async throws {
        let (first, _, id, _) = try await session(enabled: false)
        first.openExplanation(cardID: id)
        XCTAssertNotNil(first.cloudConfirmation)
        first.cloudConfirmation = nil
        let draft = "还没有发给 AI 的问题"
        first.setDraft(draft, cardID: id)
        if clear { first.setDraft("", cardID: id) }
        first.closeConversation()
        await first.flush()
        try first.cloudSettings.enable()
        let reader = restart ? ReaderSession(root: root, cloudSettings: first.cloudSettings) : first
        if restart { await reader.restore() }
        let card = try XCTUnwrap(reader.record.cards[id])
        XCTAssertEqual(card.menuState.conversationTitle, "继续对话")
        XCTAssertTrue(wire.bodies.isEmpty)
        if restart && !clear {
            XCTAssertEqual(reader.apply(.explain, to: try XCTUnwrap(card.source.text)), id)
        } else {
            reader.openExplanation(cardID: id)
        }
        XCTAssertEqual(reader.sidebar, .conversation(id))
        XCTAssertNil(reader.cloudConfirmation)
        XCTAssertEqual(reader.record.cards[id]?.conversation.draft, clear ? "" : draft)
        XCTAssertNil(reader.record.cards[id]?.conversation.pendingID)
        XCTAssertTrue(reader.conversationRequests.activeRequests.isEmpty)
        if reader.record.cards[id]?.conversation.pendingID != nil {
            try await eventually { !self.wire.bodies.isEmpty }
        }
        XCTAssertTrue(wire.bodies.isEmpty, "继续对话只恢复原卡")
        reader.requestCloudExplanation(cardID: id)
        try await eventually { self.wire.bodies.count == 1 }
        XCTAssertTrue(wire.bodies[0].contains("暖风机"))
        XCTAssertFalse(wire.bodies[0].contains(draft))
        try wire.answer(0, "低于阈值时才会启动。")
        try await waitForReply(reader, id)
        XCTAssertEqual(reader.record.cards[id]?.conversation.messages.map(\.text), ["低于阈值时才会启动。"])
        XCTAssertEqual(reader.record.cards[id]?.conversation.draft, clear ? "" : draft)
        XCTAssertEqual(wire.bodies.count, 1)
        await reader.flush()
    }

    func testInterruptedLocalCardCanStartCloudExplanationWithoutSendingOldQuestionOrDraft() async throws {
        let (reader, _, a, b) = try await session(enabled: false)
        for (index, id) in [a, b].enumerated() {
            let old = index == 0 ? [] : ["本机示例", "未答的本机问题"]
            reader.record.cards.update(id) { card in
                if !old.isEmpty {
                    card.conversation.append(.assistant, text: old[0], quote: "阈值")
                    card.conversation.append(.reader, text: old[1], quote: "阈值")
                }
                card.conversation.pendingQuote = "阈值"
                card.conversation.interrupt()
            }
            reader.openExplanation(cardID: id)
            reader.setDraft("本机草稿", cardID: id)
            XCTAssertTrue(reader.record.cards[id]?.conversation.failed == true)
            reader.requestCloudExplanation(cardID: id)
            let prompt = try XCTUnwrap(reader.cloudConfirmation)
            XCTAssertEqual(prompt.action, .explain)
            XCTAssertNil(prompt.question)
            XCTAssertEqual(wire.bodies.count, index)
            try reader.confirmCloud(prompt)
            try await eventually { self.wire.bodies.count == index + 1 }
            for excluded in old + ["本机草稿"] { XCTAssertFalse(wire.bodies[index].contains(excluded)) }
            try wire.answer(index, "阈值是触发该动作的临界值。")
            try await waitForReply(reader, id)
            let chat = try XCTUnwrap(reader.record.cards[id]?.conversation)
            XCTAssertFalse(chat.failed)
            XCTAssertEqual(chat.messages.filter { $0.cloud == nil }.map(\.text), old)
            XCTAssertEqual(chat.messages.count, old.count + 1)
            XCTAssertEqual(chat.draft, "本机草稿")
            reader.sendFollowUp(cardID: id)
            XCTAssertEqual(reader.cloudConfirmation?.action, .draft)
            XCTAssertEqual(reader.cloudConfirmation?.question, "本机草稿")
            XCTAssertEqual(wire.bodies.count, index + 1)
            reader.closeConversation()
            try reader.cloudSettings.disable()
        }
        await reader.flush()
    }

    func testReturningFromConfigurationRefreshesOnlyTheVisiblePromptWithoutSending() async throws {
        let (reader, _, id, _) = try await session(enabled: false)
        reader.openExplanation(cardID: id)
        let old = try XCTUnwrap(reader.cloudConfirmation)
        try reader.cloudSettings.save(root: "https://new.invalid", model: "trial", key: "synthetic")
        reader.refreshCloudConfirmation(old)
        let current = try XCTUnwrap(reader.cloudConfirmation)
        XCTAssertEqual(current.root, "https://new.invalid")
        XCTAssertEqual(current.model, "trial")
        XCTAssertNotEqual(old.service, current.service)
        XCTAssertNil(reader.cloudSettings.authorization)
        XCTAssertNil(reader.record.cards[id]?.conversation.pendingID)
        XCTAssertThrowsError(try reader.confirmCloud(old))
        reader.cloudConfirmation = nil
        reader.refreshCloudConfirmation(current)
        XCTAssertNil(reader.cloudConfirmation)
        XCTAssertTrue(wire.bodies.isEmpty)
        await reader.flush()
    }

    func testLocalCardRequiresExplicitSwitchAndExistingDraftConfirmation() async throws {
        let (reader, _, a, _) = try await session(enabled: false)
        reader.openExplanation(cardID: a)
        try reader.useLocalOnly(XCTUnwrap(reader.cloudConfirmation))
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.first?.text, LocalExplanation.missingExcerpt)
        try reader.cloudSettings.enable()
        reader.setDraft("仅在本机的问题", cardID: a)
        reader.sendFollowUp(cardID: a)
        try await waitForReply(reader, a)
        let local = try XCTUnwrap(reader.record.cards[a]?.conversation)
        XCTAssertEqual(local.messages.map(\.text), [LocalExplanation.missingExcerpt, "仅在本机的问题", LocalExplanation.missingExcerpt])
        XCTAssertEqual(local.messages.map(\.role), [.assistant, .reader, .assistant])
        XCTAssertTrue(local.messages.allSatisfy { $0.cloud == nil })
        XCTAssertTrue(wire.bodies.isEmpty)
        reader.setDraft("切换前的文字", cardID: a)
        reader.requestCloudExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        XCTAssertFalse(wire.bodies[0].contains("仅在本机的问题"))
        XCTAssertFalse(wire.bodies[0].contains("切换前的文字"))
        try wire.answer(0, "解释暖风机")
        try await waitForReply(reader, a)
        reader.sendFollowUp(cardID: a)
        let first = try XCTUnwrap(reader.cloudConfirmation)
        XCTAssertEqual(first.action, .draft)
        XCTAssertEqual(reader.record.cards[a]?.conversation.draft, "切换前的文字")
        reader.setDraft("切换前的文字，加一句", cardID: a)
        XCTAssertThrowsError(try reader.confirmCloud(first))
        reader.sendFollowUp(cardID: a)
        try reader.confirmCloud(XCTUnwrap(reader.cloudConfirmation))
        try await eventually { self.wire.bodies.count == 2 }
        XCTAssertTrue(wire.bodies[1].contains("切换前的文字，加一句"))
        try wire.answer(1, "可以继续")
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.count, 6)
        await reader.flush()
    }

    func testSameTermOnTwoCardsKeepsOnlyPermittedTextAndRoutesOutOfOrderAnswers() async throws {
        let (reader, sample, a, b) = try await session()
        let ink = try attachment(.init(bookID: sample.id, index: 0))
        reader.record.cards.update(a) {
            $0.attachments = [ink]
            $0.conversation.append(.reader, text: "本机测试问题", quote: "阈值")
            $0.conversation.append(.assistant, text: "本机历史", quote: "阈值")
        }
        reader.editCard(a, title: "自定义卡名", note: "NOTE-A")
        reader.changeHighlight(.blue, on: b)
        reader.openExplanation(cardID: a)
        reader.requestCloudExplanation(cardID: a)
        reader.closeConversation()
        try await eventually { self.wire.bodies.count == 1 }
        reader.openExplanation(cardID: b)
        try await eventually { self.wire.bodies.count == 2 }
        XCTAssertTrue(wire.bodies[1].contains("ONLY-B"))
        try wire.answer(1, "按水位判定")
        try await waitForReply(reader, b)
        reader.setDraft("ONLY-B 哪一年安装的？", cardID: b)
        reader.sendFollowUp(cardID: b)
        try await eventually { self.wire.bodies.count == 3 }
        try wire.answer(2, "无法核实", sources: [])
        try wire.answer(0, "暖风机启动条件", sources: [2])
        try await waitForReply(reader, a)
        try await waitForReply(reader, b)
        XCTAssertEqual(reader.activeCardID, b)
        XCTAssertEqual(reader.record.cards[b]?.displayHighlight, .blue)
        XCTAssertEqual(reader.record.cards[b]?.conversation.messages.last?.text, CloudAnswer.insufficient.text)
        reader.openExplanation(cardID: a)
        reader.setDraft("恰好12度呢？", cardID: a)
        reader.sendFollowUp(cardID: a)
        reader.setDraft("DRAFT-A", cardID: a)
        try await eventually { self.wire.bodies.count == 4 }
        try wire.answer(3, "不启动")
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.draft, "DRAFT-A")
        reader.setDraft("低一度呢？", cardID: a)
        reader.sendFollowUp(cardID: a)
        try await eventually { self.wire.bodies.count == 5 }
        for i in [0, 3, 4] {
            let body = wire.bodies[i]
            XCTAssertTrue(body.contains("暖风机"))
            for excluded in ["ONLY-B", "按水位判定", "水箱", "2018", "自定义卡名", "NOTE-A", "DRAFT-A",
                             "本机历史", "本机测试问题", ink.id.uuidString, ink.drawingData.base64EncodedString(),
                             a.uuidString, b.uuidString, sample.id, "synthetic-A"] {
                XCTAssertFalse(body.contains(excluded))
            }
        }
        XCTAssertEqual(wire.bodies[4].components(separatedBy: "低一度呢？").count, 2)
        XCTAssertEqual(wire.bodies[4].components(separatedBy: "恰好12度呢？").count, 2)
        XCTAssertTrue(wire.bodies[4].contains("暖风机启动条件"))
        XCTAssertTrue(wire.bodies[4].contains("不启动"))
        try wire.answer(4, "会启动")
        try await waitForReply(reader, a)
        let chat = try XCTUnwrap(reader.record.cards[a]?.conversation)
        XCTAssertTrue(try XCTUnwrap(chat.messages[2].sources?.first).quote.contains("12度"))
        XCTAssertEqual(reader.record.cards.items.count, 2)
        await reader.flush()
        XCTAssertFalse(reader.saveFailed)
    }

    func testRevocationDuringBackgroundRetrievalStopsWorkWithoutSending() async throws {
        let started = expectation(description: "在后台开始检索")
        let cancelled = expectation(description: "检索已取消")
        let lookup = CloudLookup { _, _, _, _ in
            XCTAssertFalse(Thread.isMainThread)
            started.fulfill()
            for _ in 0..<500 where !Task.isCancelled { Thread.sleep(forTimeInterval: 0.01) }
            if Task.isCancelled { cancelled.fulfill() }
            throw CancellationError()
        }
        let (reader, _, a, _) = try await session(lookup: lookup)
        reader.openExplanation(cardID: a)
        await fulfillment(of: [started], timeout: 3)
        reader.setDraft("新的草稿", cardID: a)
        try reader.cloudSettings.disable()
        XCTAssertNil(reader.record.cards[a]?.conversation.pendingID)
        XCTAssertTrue(reader.record.cards[a]?.conversation.failed == true)
        try reader.cloudSettings.enable()
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertTrue(wire.bodies.isEmpty)
        XCTAssertEqual(reader.record.cards[a]?.conversation.draft, "新的草稿")
        await reader.flush()
    }

    func testCloseAndRetryAfterCredentialChangeSendsOnlyOriginalQuestionAndQuote() async throws {
        let (reader, sample, a, _) = try await session()
        reader.openExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        try wire.answer(0, "旧回答")
        try await waitForReply(reader, a)
        reader.setDraft("旧问题", cardID: a)
        reader.sendFollowUp(cardID: a)
        let oldID = try XCTUnwrap(reader.record.cards[a]?.conversation.pendingID)
        try await eventually { self.wire.bodies.count == 2 }
        reader.setDraft("保留新草稿", cardID: a)
        try reader.cloudSettings.disable()
        try wire.answer(1, "已撤销的回复")
        XCTAssertTrue(reader.record.cards[a]?.conversation.failed == true)
        try reader.cloudSettings.save(root: address, model: "reader", key: "synthetic-B")
        try reader.cloudSettings.enable()
        XCTAssertTrue(reader.adjustHighlight(a, to: try text("暖风机", in: sample)))
        reader.retryExplanation(cardID: a)
        let confirmation = try XCTUnwrap(reader.cloudConfirmation)
        XCTAssertTrue(confirmation.selectionOnly)
        XCTAssertEqual(confirmation.source.anchor.quote, "阈值")
        XCTAssertEqual(confirmation.question, "旧问题")
        XCTAssertEqual(wire.bodies.count, 2)
        try reader.confirmCloud(confirmation)
        XCTAssertNotEqual(reader.record.cards[a]?.conversation.pendingID, oldID)
        try await eventually { self.wire.bodies.count == 3 }
        let body = wire.bodies[2]
        XCTAssertTrue(body.contains("阈值"))
        XCTAssertTrue(body.contains("控制"))
        XCTAssertTrue(body.contains("Lin"))
        for excluded in ["暖风机", "旧回答", "已撤销的回复", "保留新草稿"] { XCTAssertFalse(body.contains(excluded)) }
        XCTAssertEqual(body.components(separatedBy: "旧问题").count, 2)
        try wire.answer(2, "针对原引文的回答")
        try await waitForReply(reader, a)
        let chat = try XCTUnwrap(reader.record.cards[a]?.conversation)
        XCTAssertEqual(chat.messages.filter { $0.role == .reader }.count, 1)
        XCTAssertEqual(chat.messages.map(\.text), ["旧回答", "旧问题", "针对原引文的回答"])
        XCTAssertEqual(chat.messages.last?.sources?.first?.quote, "阈值")
        XCTAssertEqual(chat.draft, "保留新草稿")
        reader.sendFollowUp(cardID: a)
        XCTAssertEqual(reader.cloudConfirmation?.action, .draft)
        await reader.flush()
    }
}

extension CloudSessionTests {
    func testReopenedBookRetainsLiveRequestButColdStartNeverResends() async throws {
        let (reader, sample, a, _) = try await session()
        reader.openExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        let pending = try XCTUnwrap(reader.record.cards[a]?.conversation.pendingID)
        let other = try makeBook(lines: ["另一本书"])
        try await reader.open(.file(other.url))
        try await reader.open(.shelf(sample.id))
        XCTAssertEqual(reader.record.cards[a]?.conversation.pendingID, pending)
        let cold = ReaderSession(root: root, cloudSettings: CloudSettings(transport: wire.send))
        await cold.restore()
        XCTAssertTrue(cold.record.cards[a]?.conversation.failed == true)
        XCTAssertNil(cold.record.cards[a]?.conversation.pendingID)
        XCTAssertEqual(wire.bodies.count, 1)
        try wire.answer(0, "现场继续")
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.map(\.text), ["现场继续"])
        await reader.flush()
    }

    func testReturnAfterReplyToInactiveBookPreservesPositionAndDraftAndNeverSendsAgain() async throws {
        let (reader, sample, a, b) = try await session()
        reader.rememberList(top: b, offset: 17)
        reader.openExplanation(cardID: a)
        reader.setDraft("下一次问题", cardID: a)
        let position = ReadingPosition(pageIndex: 1, pagePoint: CGPoint(x: 100, y: 88), fitRatio: 1.25)
        reader.savePosition(position)
        try await eventually { self.wire.bodies.count == 1 }
        let other = try makeBook(lines: ["另一本书"])
        try await reader.open(.file(other.url))
        try wire.answer(0, "原书的迟到说明")
        try await eventually { reader.conversationRequests.activeRequests.isEmpty }
        await reader.flush()
        XCTAssertTrue(reader.record.cards.items.isEmpty)
        XCTAssertNil(reader.activeCardID)
        try await reader.open(.shelf(sample.id))
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.map(\.text), ["原书的迟到说明"])
        XCTAssertEqual(reader.record.cards[a]?.conversation.draft, "下一次问题")
        XCTAssertEqual(reader.record.position, position)
        XCTAssertEqual(reader.record.listPosition, .init(top: b, offset: 17))
        XCTAssertEqual(wire.bodies.count, 1)
    }

    func testDeletingCardInvalidatesOldReplyEvenWhenUndone() async throws {
        let (reader, _, a, _) = try await session()
        reader.openExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        reader.deleteCard(a)
        reader.undoRemoval()
        XCTAssertTrue(reader.record.cards[a]?.conversation.failed == true)
        reader.openExplanation(cardID: a)
        reader.retryExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 2 }
        try wire.answer(0, "删除前")
        try wire.answer(1, "撤销后主动重试")
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.map(\.text), ["撤销后主动重试"])
        await reader.flush()
    }

    func testFailedDeleteKeepsReplyButDeletedBookCannotBeRebuiltAfterReimport() async throws {
        let (reader, sample, a, b) = try await session()
        reader.openExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        let shelf = try await reader.library.shelf()
        let old = try XCTUnwrap(shelf.first)
        let renamed = try await reader.renameBook(old, to: "新书名")
        do { _ = try await reader.deleteBook(old); XCTFail("过期确认应被拒绝") }
        catch LibraryEditError.stale { }
        try wire.answer(0, "保留的回答")
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.last?.text, "保留的回答")
        reader.openExplanation(cardID: b)
        try await eventually { self.wire.bodies.count == 2 }
        let other = try makeBook(lines: ["另一本书"])
        try await reader.open(.file(other.url))
        _ = try await reader.deleteBook(XCTUnwrap(renamed.first))
        let directory = root.appending(path: sample.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        try await reader.open(.file(sample.url))
        try wire.answer(1, "禁止复建")
        await reader.flush()
        XCTAssertTrue(reader.record.cards.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "reader.json").path))
    }

    func testRetryStorageOfOffBookAnswerDoesNotCallServiceAgain() async throws {
        let marker = folder.appending(path: "full")
        let (reader, sample, a, _) = try await session(writer: { data, url in
            if FileManager.default.fileExists(atPath: marker.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        })
        reader.openExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        let other = try makeBook(lines: ["另一本书"])
        try await reader.open(.file(other.url))
        try Data().write(to: marker)
        try wire.answer(0, "只需要本地重试")
        try await eventually { reader.saveFailed }
        let shelf = try await reader.library.shelf()
        do { _ = try await reader.deleteBook(XCTUnwrap(shelf.last)); XCTFail("未保存的书应受保护") }
        catch LibraryError.unsaved { }
        try FileManager.default.removeItem(at: marker)
        await reader.retry()
        XCTAssertFalse(reader.saveFailed)
        try await reader.open(.shelf(sample.id))
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.map(\.text), ["只需要本地重试"])
        XCTAssertEqual(wire.bodies.count, 1)
    }

    func testNewEndpointRequiresFreshExplanationAndAbandonDoesNotResend() async throws {
        let (reader, _, a, _) = try await session()
        reader.openExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        try wire.answer(0, "旧服务回答")
        try await waitForReply(reader, a)
        reader.setDraft("旧问题", cardID: a)
        reader.sendFollowUp(cardID: a)
        try await eventually { self.wire.bodies.count == 2 }
        try wire.fail(1)
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.cloudFailure, .service(.timeout))
        reader.setDraft("保留草稿", cardID: a)
        try reader.cloudSettings.save(root: "https://new.invalid", model: "reader", key: "synthetic-B")
        try reader.cloudSettings.enable()
        reader.retryExplanation(cardID: a)
        XCTAssertEqual(reader.cloudRetryState(cardID: a), .restart)
        XCTAssertNil(reader.record.cards[a]?.conversation.pendingID)
        reader.abandonRetry(cardID: a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.messages.last?.text, "旧问题")
        reader.sendFollowUp(cardID: a)
        XCTAssertNil(reader.record.cards[a]?.conversation.pendingID)
        XCTAssertEqual(wire.bodies.count, 2)
        reader.requestCloudExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 3 }
        for text in ["旧问题", "旧服务回答", "保留草稿"] { XCTAssertFalse(wire.bodies[2].contains(text)) }
        try wire.answer(2, "新服务回答")
        try await waitForReply(reader, a)
        reader.sendFollowUp(cardID: a)
        XCTAssertEqual(reader.cloudConfirmation?.action, .draft)
        XCTAssertEqual(reader.record.cards[a]?.conversation.draft, "保留草稿")
        await reader.flush()
    }
}

extension CloudSessionTests {
    func testLocalChoiceInSettingsInvalidatesAnEarlierUnconfirmedRequest() async throws {
        let (reader, _, a, _) = try await session(enabled: false)
        reader.openExplanation(cardID: a)
        let prompt = try XCTUnwrap(reader.cloudConfirmation)
        try reader.cloudSettings.disable()
        XCTAssertThrowsError(try reader.confirmCloud(prompt))
        XCTAssertTrue(reader.cloudSettings.localOnly)
        XCTAssertNil(reader.record.cards[a]?.conversation.pendingID)
        XCTAssertTrue(wire.bodies.isEmpty)
        await reader.flush()
    }

    func testMovingSelectionDuringRetrievalStopsAtTheLastAuthorizationCheck() async throws {
        let started = expectation(description: "本轮检索已完成，等待交付材料")
        let gate = DispatchSemaphore(value: 0)
        let lookup = CloudLookup { book, anchor, question, related in
            let result = try ChapterRetrieval.context(book: book, anchor: anchor, question: question, includeRelated: related)
            started.fulfill()
            guard gate.wait(timeout: .now() + 3) == .success else { throw CancellationError() }
            return result
        }
        let (reader, sample, a, _) = try await session(lookup: lookup)
        reader.openExplanation(cardID: a)
        await fulfillment(of: [started], timeout: 3)
        XCTAssertTrue(reader.adjustHighlight(a, to: try text("暖风机", in: sample)))
        gate.signal()
        try await waitForReply(reader, a)
        XCTAssertEqual(reader.record.cards[a]?.conversation.cloudFailure, .sourceChanged)
        XCTAssertEqual(reader.record.cards[a]?.displayHighlight, .yellow)
        XCTAssertTrue(wire.bodies.isEmpty)
        await reader.flush()
    }

    func testModelChangeKeepsHistoryButChapterChangeStopsOldRetryAndRequiresFreshContext() async throws {
        let (reader, _, a, _) = try await session()
        reader.openExplanation(cardID: a)
        try await eventually { self.wire.bodies.count == 1 }
        try wire.answer(0, "原模型的说明")
        try await waitForReply(reader, a)
        try reader.cloudSettings.save(root: address, model: "updated")
        try reader.cloudSettings.enable()
        reader.setDraft("旧章问题", cardID: a)
        reader.sendFollowUp(cardID: a)
        try await eventually { self.wire.bodies.count == 2 }
        XCTAssertTrue(wire.bodies[1].contains("原模型的说明"))
        XCTAssertTrue(wire.bodies[1].contains("updated"))
        try wire.fail(1)
        try await waitForReply(reader, a)
        var chapter = ChapterDraft(book: try XCTUnwrap(reader.book))
        try chapter.apply(.split(title: "其他控制器", firstPage: 2), at: 0)
        try await reader.saveChapters(chapter)
        XCTAssertEqual(reader.cloudRetryState(cardID: a), .restart)
        reader.retryExplanation(cardID: a)
        XCTAssertNil(reader.record.cards[a]?.conversation.pendingID)
        reader.abandonRetry(cardID: a)
        reader.setDraft("当前章问题", cardID: a)
        reader.sendFollowUp(cardID: a)
        try await eventually { self.wire.bodies.count == 3 }
        XCTAssertTrue(wire.bodies[2].contains("当前章问题"))
        XCTAssertFalse(wire.bodies[2].contains("原模型的说明"))
        XCTAssertFalse(wire.bodies[2].contains("旧章问题"))
        try wire.answer(2, "调整后的说明")
        try await waitForReply(reader, a)
        await reader.flush()
        let book = try XCTUnwrap(reader.book)
        let bytes = try Data(contentsOf: root.appending(path: book.id).appending(path: "reader.json"))
        let stored = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(stored.contains("synthetic-A"))
        XCTAssertEqual(stored.components(separatedBy: "当前章问题").count, 2)
    }

    func testReadOnlyAndInkOnlyCardsNeverSendAndExplicitExplanationDoesNotRestoreHighlight() async throws {
        let (reader, sample, a, _) = try await session()
        reader.readOnly = true
        reader.openExplanation(cardID: a)
        reader.requestCloudExplanation(cardID: a)
        XCTAssertNil(reader.record.cards[a]?.conversation.pendingID)
        reader.readOnly = false
        let copy = try attachment(.init(bookID: sample.id, index: 0))
        var handwritten = ReadingCard(id: UUID(), source: .ink(copy.page, copy.region))
        handwritten.attachments = [copy]
        reader.record.cards.insert(handwritten)
        reader.openExplanation(cardID: handwritten.id)
        reader.requestCloudExplanation(cardID: handwritten.id)
        try await waitForReply(reader, handwritten.id)
        XCTAssertTrue(wire.bodies.isEmpty)
        reader.editCard(a, title: "", note: "保留卡片")
        reader.removeHighlight(a)
        XCTAssertEqual(reader.apply(.explain, to: try text("阈值", in: sample)), a)
        try await eventually { self.wire.bodies.count == 1 }
        try wire.answer(0, "完整解释")
        try await waitForReply(reader, a)
        XCTAssertTrue(reader.record.cards[a]?.hasExplanation == true)
        XCTAssertNil(reader.record.cards[a]?.displayHighlight)
        await reader.flush()
    }
}

private extension BookLibrary {
    /// 只在测试中占住书库队列，让真实 saveChapters 已进入等待却还没提交。
    func pauseChapterWrite(started: XCTestExpectation, release: DispatchSemaphore) {
        started.fulfill()
        XCTAssertEqual(release.wait(timeout: .now() + 10), .success)
    }
}

@MainActor
private final class StoredCardGate {
    private let release = AsyncStream<Void>.makeStream()
    private(set) var loaded = false

    func pause() async {
        loaded = true
        for await _ in release.stream { break }
    }

    func resume() { release.continuation.finish() }
}

extension CloudSessionTests {
    /// A 已完成 PDF 检索，等 B 切入后再交付。离书核验时，读到 A 的真实存档后再暂停一次。
    private func pausedLookup() async throws -> (ReaderSession, Book, UUID, DispatchSemaphore, StoredCardGate) {
        let retrieved = expectation(description: "A 检索完成")
        let release = DispatchSemaphore(value: 0)
        let gate = StoredCardGate()
        var lookup = CloudLookup { book, anchor, question, related in
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: question, includeRelated: related)
            retrieved.fulfill()
            guard release.wait(timeout: .now() + 10) == .success else { throw CancellationError() }
            return context
        }
        let read = lookup.storedCard
        lookup.storedCard = { store, request in
            let current = try await read(store, request)
            await gate.pause()
            return current
        }
        let (reader, sample, id, _) = try await session(lookup: lookup)
        reader.openExplanation(cardID: id)
        await fulfillment(of: [retrieved], timeout: 3)
        let other = try makeBook(lines: ["另一册的文字"])
        try await reader.open(.file(other.url))
        XCTAssertEqual(reader.book?.id, other.id)
        return (reader, sample, id, release, gate)
    }

    func testSavingChaptersInBookBDoesNotInterruptBookALookup() async throws {
        let (reader, original, id, release, gate) = try await pausedLookup()
        let libraryGate = DispatchSemaphore(value: 0)
        defer { release.signal(); libraryGate.signal(); gate.resume() }
        let blocked = expectation(description: "阻塞 B 目录写入")
        let holder = Task { await reader.library.pauseChapterWrite(started: blocked, release: libraryGate) }
        await fulfillment(of: [blocked], timeout: 3)
        var draft = ChapterDraft(book: try XCTUnwrap(reader.book))
        try draft.apply(.update(title: "另一册的修订", firstPage: 1), at: 0)
        let editing = Task { try await reader.saveChapters(draft) }
        try await eventually { reader.chapterSaving }
        release.signal()
        try await eventually { gate.loaded || reader.conversationRequests.activeRequests.isEmpty }
        XCTAssertTrue(reader.chapterSaving)
        XCTAssertTrue(gate.loaded, "B 的分章不能阻止 A 的离书核验")
        libraryGate.signal()
        await holder.value
        try await editing.value
        gate.resume()
        try await eventually { !self.wire.bodies.isEmpty || reader.conversationRequests.activeRequests.isEmpty }
        XCTAssertEqual(wire.bodies.count, 1)
        if !wire.bodies.isEmpty {
            XCTAssertFalse(wire.bodies[0].contains("另一册"))
            try wire.answer(0, "原书说明")
        }
        try await eventually { reader.conversationRequests.activeRequests.isEmpty }
        XCTAssertTrue(reader.record.cards.items.isEmpty)
        try await reader.open(.shelf(original.id))
        XCTAssertEqual(reader.record.cards[id]?.conversation.messages.map(\.text), ["原书说明"])
        XCTAssertNil(reader.record.cards[id]?.conversation.cloudFailure)
        XCTAssertEqual(wire.bodies.count, 1)
    }

    func testReturningToBookADuringStoredCardReadChecksReopenedCardAndSendsExactlyOnce() async throws {
        let (reader, original, id, release, gate) = try await pausedLookup()
        defer { release.signal(); gate.resume() }
        release.signal()
        try await eventually { gate.loaded }
        try await reader.open(.shelf(original.id))
        XCTAssertNotNil(reader.record.cards[id]?.conversation.pendingID)
        reader.openExplanation(cardID: id)
        reader.setDraft("回到 A 后的新草稿", cardID: id)
        gate.resume()
        try await eventually { !self.wire.bodies.isEmpty || reader.conversationRequests.activeRequests.isEmpty }
        XCTAssertEqual(wire.bodies.count, 1)
        if !wire.bodies.isEmpty {
            XCTAssertFalse(wire.bodies[0].contains("新草稿"))
            try wire.answer(0, "原卡说明")
        }
        try await waitForReply(reader, id)
        XCTAssertEqual(reader.record.cards[id]?.conversation.messages.map(\.text), ["原卡说明"])
        XCTAssertEqual(reader.record.cards[id]?.conversation.draft, "回到 A 后的新草稿")
        XCTAssertNil(reader.record.cards[id]?.conversation.cloudFailure)
        XCTAssertEqual(wire.bodies.count, 1)
        await reader.flush()
    }

    func testSelectionEditedDuringStoredCardReadCannotUseOriginalAuthorization() async throws {
        let (reader, original, id, release, gate) = try await pausedLookup()
        defer { release.signal(); gate.resume() }
        release.signal()
        try await eventually { gate.loaded }
        try await reader.open(.shelf(original.id))
        XCTAssertTrue(reader.adjustHighlight(id, to: try text("暖风机", in: original)))
        let other = try makeBook(lines: ["又一次离开原书"])
        try await reader.open(.file(other.url))
        gate.resume()
        try await eventually { !self.wire.bodies.isEmpty || reader.conversationRequests.activeRequests.isEmpty }
        XCTAssertTrue(wire.bodies.isEmpty, "即使最终又离开 A，也不能使用切换前读出的等候记录")
        if !wire.bodies.isEmpty { try wire.fail(0) }
        try await reader.open(.shelf(original.id))
        try await waitForReply(reader, id)
        XCTAssertEqual(reader.record.cards[id]?.conversation.cloudFailure, .sourceChanged)
        XCTAssertEqual(reader.record.cards[id]?.source.text?.quote, "暖风机")
        await reader.flush()
    }
}
