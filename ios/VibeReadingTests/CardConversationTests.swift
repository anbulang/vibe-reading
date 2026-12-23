import XCTest
import PDFKit
import SwiftUI
@testable import VibeReading

actor ControlledExplanations: ExplanationProviding {
    var requests: [ExplanationRequest] = []
    private var replies: [UUID: CheckedContinuation<String, Error>] = [:]

    func reply(to request: ExplanationRequest) async throws -> String {
        requests.append(request)
        return try await withCheckedThrowingContinuation { replies[request.requestID] = $0 }
    }

    func get(_ n: Int) async throws -> ExplanationRequest {
        for _ in 0..<100 where requests.count <= n { try await Task.sleep(for: .milliseconds(5)) }
        guard requests.count > n else { throw CocoaError(.fileReadUnknown) }
        return requests[n]
    }

    func answer(_ request: ExplanationRequest, with text: String?) {
        let promise = replies.removeValue(forKey: request.requestID)
        if let text { promise?.resume(returning: text) }
        else { promise?.resume(throwing: CocoaError(.fileReadUnknown)) }
    }
}

@MainActor
final class CardConversationTests: XCTestCase {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let bot = ControlledExplanations()
    var books: URL { root.appending(path: "Books") }

    func testExcerptCompactsOnlyWhenTypingInShortHistoryAndResetsWithSpace() {
        var layout = ConversationExcerptLayout()
        let short = ConversationExcerptLayout.Space(height: 167.5, offset: 0)
        let tall = ConversationExcerptLayout.Space(height: 589.5, offset: 0)
        layout.update(short, editing: false)
        XCTAssertFalse(layout.compact)
        layout.update(tall, editing: true)
        XCTAssertFalse(layout.compact, "有足够高度时，仅获得焦点不应折叠")
        layout.update(short, editing: true)
        XCTAssertTrue(layout.compact)
        layout.showDetails = true
        layout.update(.init(height: 120, offset: 0), editing: true)
        XCTAssertTrue(layout.showDetails, "输入换行不应关闭主动展开的内容")
        layout.update(tall, editing: true)
        XCTAssertFalse(layout.compact)
        layout.update(short, editing: true)
        XCTAssertFalse(layout.showDetails)
        layout.update(short, editing: false)
        XCTAssertFalse(layout.compact)
    }

    func testExcerptDoesNotResizeAboveMessagesWhileReadingHistory() {
        var layout = ConversationExcerptLayout()
        layout.update(.init(height: 167.5, offset: 420), editing: true)
        XCTAssertFalse(layout.compact, "历史上方的内容变矮会改变阅读位置")
        layout.update(.init(height: 167.5, offset: -2), editing: true)
        XCTAssertTrue(layout.compact)
        layout.update(.init(height: 589.5, offset: 420), editing: false)
        XCTAssertTrue(layout.compact, "收键盘时也要避免上方内容变高")
        layout.update(.init(height: 589.5, offset: 0), editing: false)
        XCTAssertFalse(layout.compact)
    }

    private func longExcerptBar(page: Int, expanded: Bool) throws -> ConversationExcerptBar {
        var cards = ChapterCards()
        var anchor = CardSample.anchor(page: page - 1, text: String(repeating: "长选段跨行\n", count: 70))
        anchor.needsReview = true
        let id = cards.upsert(anchor, action: .mark(.yellow))
        return ConversationExcerptBar(card: try XCTUnwrap(cards[id]), expanded: expanded, toggle: {}, locate: {})
    }

    func testCompactExcerptShowsPageDigitsWithLargestTextInNarrowSidebar() throws {
        func renderedBar(page: Int, expanded: Bool) throws -> UIImage {
            let bar = try longExcerptBar(page: page, expanded: expanded)
                .frame(width: 280)
                .dynamicTypeSize(.accessibility5)
                .environment(\.colorScheme, .light)
                .background(Color.white)
            let renderer = ImageRenderer(content: bar)
            renderer.scale = 2
            return try XCTUnwrap(renderer.uiImage)
        }

        for expanded in [false, true] {
            let image = try renderedBar(page: 1087, expanded: expanded)
            let attachment = XCTAttachment(image: image)
            attachment.name = expanded ? "page-1087-expanded" : "page-1087-collapsed"
            attachment.lifetime = .keepAlways
            add(attachment)

            // 朗读标签始终有页码。保持其他内容不变，逐位改数字，检查实际画面。
            let pixels = try XCTUnwrap(image.pngData())
            XCTAssertEqual(pixels, try XCTUnwrap(renderedBar(page: 1087, expanded: expanded).pngData()))
            for other in [2087, 1187, 1097, 1088] {
                let changed = try XCTUnwrap(renderedBar(page: other, expanded: expanded).pngData())
                XCTAssertNotEqual(pixels, changed, "窄栏最大字号下，1087 与 \(other) 应能区分，展开状态 \(expanded)")
            }
        }
    }

    func testExcerptBarLeavesRoomForAnAnswerWithLongQuoteAndLargeText() throws {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            for open in [false, true] {
                let bar = try longExcerptBar(page: 1087, expanded: open).dynamicTypeSize(size)
                // 320 点侧栏减去消息区两侧各 20 点。高度不设限，避免测量时强制压扁。
                let actual = UIHostingController(rootView: bar).sizeThatFits(in: .init(width: 280, height: 1600))
                XCTAssertLessThanOrEqual(actual.width, 280)
                XCTAssertGreaterThanOrEqual(actual.height, 44)
                XCTAssertLessThanOrEqual(actual.height + 18 + 77, 167.5, "一行摘要应为原样书回答留出空间")
            }
        }
    }

    func testNewReplyHeaderFitsNarrowSidebarWithoutMovingHistoryAtLargestText() throws {
        let session = ReaderSession(root: books)
        let id = session.record.cards.upsert(CardSample.anchor(), action: .mark(.yellow))
        let card = try XCTUnwrap(session.record.cards[id])
        let pane = ConversationPane(session: session, card: card, wide: false, openSettings: {}, edit: {})
        let proposal = CGSize(width: 320, height: 800)
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            func measure(showReply: Bool) -> CGSize {
                let header = pane.header(showsNewReply: showReply).dynamicTypeSize(size)
                return UIHostingController(rootView: header).sizeThatFits(in: proposal)
            }
            let before = measure(showReply: false)
            let after = measure(showReply: true)
            XCTAssertGreaterThanOrEqual(before.height, 44)
            XCTAssertLessThanOrEqual(after.width, proposal.width, "顶栏超出窄侧栏 \(size)")
            XCTAssertEqual(after.height, before.height, accuracy: 1, "新回复推动了旧消息 \(size)")
        }
    }

    func testReadingHistoryDoesNotFollowRepliesOrKeyboardUntilExplicitReturn() {
        var scroll = ConversationScroll()
        let answer = CardConversation.Message(role: .assistant, text: "新回复")
        scroll.positionChanged(nearEnd: false, userMoved: true)
        XCTAssertFalse(scroll.followsLatest)
        XCTAssertFalse(scroll.showsNewReply)
        XCTAssertFalse(scroll.messagesAdded([answer]))
        XCTAssertTrue(scroll.showsNewReply)
        scroll.positionChanged(nearEnd: false, userMoved: false)
        XCTAssertFalse(scroll.followsLatest, "聚焦输入框改变可视高度，不能中断阅读")
        XCTAssertTrue(scroll.showsNewReply)
        scroll.returnToLatest()
        XCTAssertTrue(scroll.followsLatest)
        XCTAssertFalse(scroll.showsNewReply)
        XCTAssertTrue(scroll.messagesAdded([answer]))
    }

    func testReplyAtStartOfAnUpwardDragDoesNotInterruptGesture() {
        var scroll = ConversationScroll()
        let answer = CardConversation.Message(role: .assistant, text: "新的说明")
        XCTAssertFalse(scroll.messagesAdded([answer], scrolling: true))
        XCTAssertTrue(scroll.showsNewReply)
        scroll.positionChanged(nearEnd: false, userMoved: true)
        XCTAssertFalse(scroll.followsLatest)
        scroll.positionChanged(nearEnd: true, userMoved: true)
        XCTAssertFalse(scroll.showsNewReply)
        XCTAssertTrue(scroll.messagesAdded([answer]))
    }

    func testReaderSendRestoresFollowingEvenWhenLocalReplyIsBatched() {
        let own = CardConversation.Message(role: .reader, text: "步长是 2 呢？")
        let answer = CardConversation.Message(role: .assistant, text: "向前移动两个位置")
        for messages in [[own], [own, answer]] {
            var scroll = ConversationScroll()
            scroll.positionChanged(nearEnd: false, userMoved: true)
            XCTAssertFalse(scroll.messagesAdded([answer]))
            XCTAssertTrue(scroll.messagesAdded(messages[...]))
            XCTAssertTrue(scroll.followsLatest)
            XCTAssertFalse(scroll.showsNewReply)
        }
    }

    func testMessageHeightAloneDoesNotCancelFollowingAndManualReturnClearsBadge() {
        let reply = CardConversation.Message(role: .assistant, text: "说明")
        var scroll = ConversationScroll()
        scroll.positionChanged(nearEnd: false, userMoved: false)
        XCTAssertTrue(scroll.messagesAdded([reply]), "新消息增高不能被当作用户上翻")
        scroll.positionChanged(nearEnd: false, userMoved: true)
        XCTAssertFalse(scroll.messagesAdded([reply]))
        XCTAssertTrue(scroll.showsNewReply)
        let other = ConversationScroll()
        XCTAssertFalse(other.showsNewReply)
        XCTAssertTrue(other.followsLatest)
        scroll.positionChanged(nearEnd: true, userMoved: true)
        XCTAssertFalse(scroll.showsNewReply)
        XCTAssertTrue(scroll.messagesAdded([reply]))
        XCTAssertFalse(scroll.messagesAdded([]))
    }

    func setupCards() async throws -> (ReaderSession, UUID, UUID) {
        let session = ReaderSession(root: books, explanation: bot)
        let controller = try await testReader(in: root, session: session)
        controller.stop()
        session.controller = nil
        let book = try XCTUnwrap(session.book?.id)
        session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: book))
        session.apply(.mark(.yellow), to: CardSample.anchor(at: 60, page: 0, book: book))
        let cards = session.chapterItems
        return (session, try XCTUnwrap(cards.first?.id), try XCTUnwrap(cards.last?.id))
    }

    func resolve(_ request: ExplanationRequest, with text: String?, session: ReaderSession) async throws {
        await bot.answer(request, with: text)
        for _ in 0..<100 where session.record.cards[request.cardID]?.conversation.pendingID != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertNil(session.record.cards[request.cardID]?.conversation.pendingID)
    }

    func testOldExplanationWithoutColorIsVisibleUntilExplicitlyUnmarked() async throws {
        let (session, _, _) = try await setupCards()
        let book = try XCTUnwrap(session.book)
        let anchor = CardSample.anchor(at: 85, page: 0, book: book.id)
        // 旧版直接解释时只保存聊天，未写入高亮颜色。
        let id = session.record.cards.upsert(anchor, action: .explain)
        session.record.cards.update(id) {
            $0.conversation.messages = [.init(role: .assistant, text: "保留旧对话")]
        }
        XCTAssertNil(session.record.cards[id]?.highlight)
        session.changed(immediate: true)
        await session.flush()
        let restored = ReaderSession(root: books)
        await restored.restore()
        XCTAssertEqual(restored.record.cards[id]?.displayHighlight, .aurora)
        restored.removeHighlight(id)
        await restored.flush()
        let unmarked = ReaderSession(root: books)
        await unmarked.restore()
        XCTAssertNil(unmarked.record.cards[id]?.displayHighlight)
        XCTAssertEqual(unmarked.record.cards[id]?.conversation.messages.first?.text, "保留旧对话")
        unmarked.apply(.mark(.yellow), to: anchor)
        XCTAssertEqual(unmarked.record.cards[id]?.displayHighlight, .aurora)
    }

    func testAuroraFollowsRealReplyAndSurvivesReopenAndOverrides() async throws {
        let (session, blue, yellow) = try await setupCards()
        session.openExplanation(cardID: yellow)
        let pending = try await bot.get(0)
        XCTAssertEqual(session.record.cards[yellow]?.displayHighlight, .yellow)
        try await resolve(pending, with: nil, session: session)
        XCTAssertEqual(session.record.cards[yellow]?.displayHighlight, .yellow)
        session.retryExplanation(cardID: yellow)
        try await resolve(bot.get(1), with: "这是关于词元的解释。", session: session)
        XCTAssertEqual(session.record.cards[yellow]?.displayHighlight, .aurora)
        XCTAssertEqual(session.record.cards[yellow]?.highlight, .yellow)
        session.openExplanation(cardID: blue)
        try await resolve(bot.get(2), with: "第二段的解释", session: session)
        XCTAssertTrue(session.record.cards[blue]?.hasExplanation == true)
        XCTAssertEqual(session.record.cards[blue]?.displayHighlight, .blue)
        session.closeConversation()
        await session.flush()
        let restored = ReaderSession(root: books)
        await restored.restore()
        XCTAssertEqual(restored.record.cards[yellow]?.displayHighlight, .aurora)
        restored.changeHighlight(.yellow, on: yellow)
        XCTAssertEqual(restored.record.cards[yellow]?.displayHighlight, .yellow)
        restored.changeHighlight(.aurora, on: yellow)
        XCTAssertEqual(restored.record.cards[yellow]?.displayHighlight, .aurora)
        restored.removeHighlight(yellow)
        XCTAssertNil(restored.record.cards[yellow]?.displayHighlight)
        XCTAssertTrue(restored.record.cards[yellow]?.hasExplanation == true)
        await restored.flush()
    }

    func testReplyWhileOtherCardIsOpen() async throws {
        let (session, a, b) = try await setupCards()
        session.openExplanation(cardID: a)
        session.openExplanation(cardID: a)
        session.setDraft("还有一点", cardID: a)
        let first = try await bot.get(0)
        session.closeConversation()
        session.openExplanation(cardID: b)
        let second = try await bot.get(1)
        try await resolve(first, with: "A 的模拟解释", session: session)
        let requests = await bot.requests
        XCTAssertEqual(requests.filter { $0.cardID == a }.count, 1)
        XCTAssertEqual(session.sidebar, .conversation(b))
        XCTAssertEqual(session.record.cards[a]?.conversation.draft, "还有一点")
        XCTAssertEqual(session.record.cards[a]?.conversation.messages.last?.text, "A 的模拟解释")
        XCTAssertTrue(session.record.cards[b]?.conversation.messages.isEmpty == true)
        XCTAssertEqual(session.record.cards.items.count, 2)
        try await resolve(second, with: "B 的说明", session: session)
        session.openExplanation(cardID: a)
        XCTAssertNil(session.record.cards[a]?.conversation.pendingID)
        await session.flush()
    }

    func testRetryDoesNotDuplicateQuestion() async throws {
        let (session, a, _) = try await setupCards()
        session.openExplanation(cardID: a)
        try await resolve(bot.get(0), with: "举例", session: session)
        session.setDraft("步长是 2 呢？", cardID: a)
        session.sendFollowUp(cardID: a)
        session.sendFollowUp(cardID: a)
        let failed = try await bot.get(1)
        try await resolve(failed, with: nil, session: session)
        XCTAssertEqual(session.record.cards[a]?.conversation.failed, true)
        session.retryExplanation(cardID: a)
        let fresh = try await bot.get(2)
        XCTAssertNotEqual(failed.requestID, fresh.requestID)
        XCTAssertEqual(failed.question, fresh.question)
        session.receive(failed, reply: "过期解释")
        try await resolve(fresh, with: "向前移动 2 个位置", session: session)
        let chat = try XCTUnwrap(session.record.cards[a]?.conversation)
        XCTAssertEqual(chat.messages.map(\.text), ["举例","步长是 2 呢？","向前移动 2 个位置"])
        XCTAssertTrue(chat.draft.isEmpty)
        XCTAssertFalse(chat.failed)
        await session.flush()
    }

    func testRestoreUnsentDraft() async throws {
        let (session, a, b) = try await setupCards()
        session.rememberList(top: a, offset: 52)
        session.openExplanation(cardID: a)
        try await resolve(bot.get(0), with: "已完成", session: session)
        session.setDraft("未发送", cardID: a)
        session.closeConversation()
        session.openExplanation(cardID: b)
        let pending = try await bot.get(1)
        session.closeConversation()
        await session.flush()
        let other = ReaderSession(root: books, explanation: bot)
        await other.restore()
        XCTAssertEqual(other.sidebar, .cards)
        XCTAssertEqual(other.record.listPosition?.top, a)
        XCTAssertEqual(other.record.listPosition?.offset, 52)
        XCTAssertEqual(other.record.cards[a]?.conversation.draft, "未发送")
        XCTAssertEqual(other.record.cards[a]?.conversation.messages.last?.text, "已完成")
        XCTAssertEqual(other.record.cards[b]?.conversation.failed, true)
        XCTAssertNil(other.record.cards[b]?.conversation.pendingID)
        other.openExplanation(cardID: b)
        let count = await bot.requests.count
        XCTAssertEqual(count, 2)
        XCTAssertNil(other.record.cards[b]?.conversation.pendingID)
        try await resolve(pending, with: "原会话", session: session)
        await session.flush()
    }

    func testLateReplyPreservesNewPosition() async throws {
        let (session, a, _) = try await setupCards()
        session.openExplanation(cardID: a)
        let request = try await bot.get(0)
        let later = ReadingPosition(pageIndex: 2, pagePoint: .init(x: 155, y: 340), fitRatio: 1.5)
        session.savePosition(later)
        try await resolve(request, with: "上一张卡", session: session)
        await session.flush()
        let restored = ReaderSession(root: books)
        await restored.restore()
        XCTAssertEqual(restored.record.position, later)
        XCTAssertEqual(restored.record.cards[a]?.conversation.messages.last?.text, "上一张卡")
    }

    func testSwitchedBooksIgnoreOldReplies() async throws {
        let (session, a, _) = try await setupCards()
        session.openExplanation(cardID: a)
        let request = try await bot.get(0)
        let other = root.appending(path: "other.pdf")
        try SamplePDF.make(pages: 4).write(to: other)
        await session.load(other)
        XCTAssertNotEqual(session.book?.id, request.bookID)
        try await resolve(request, with: "旧书", session: session)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.activeCardID)
        await session.flush()
    }

    func testPencilPreviewMakesNoRequest() async throws {
        let session = ReaderSession(root: books, explanation: bot)
        let reader = try await testReader(in: root, session: session)
        defer { reader.stop() }
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let matched = try XCTUnwrap(doc.findString("window",withOptions: []).first)
        let line = reader.pdf.convert(matched.bounds(for:page),from:page)
        let point = CGPoint(x:line.midX,y:line.midY)
        let selection = reader.selection
        func start() throws -> (UUID,CGPoint) {
            let id = UUID()
            selection.sample(.began(id, point, 0, nil))
            if let range = selection.temporary?.ranges.first, let contents = page.string as NSString? {
                XCTAssertEqual(contents.substring(with: range), selection.temporary?.quote)
            }
            selection.advance(id, time: 350)
            let frame = try XCTUnwrap(selection.proposedMenu?.frame,
                "选区 \(String(describing: selection.temporary)) 落点 \(point) 阅读区 \(selection.visible)")
            let target = CGPoint(x: frame.maxX - 40,y: frame.midY)
            selection.sample(.moved(id, target, 370, nil))
            return (id,target)
        }
        let (first, _) = try start()
        XCTAssertTrue(session.record.cards.items.isEmpty)
        selection.sample(.moved(first, point, 400, nil))
        selection.sample(.ended(first, point))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        selection.cancel()
        let cancelled = try start()
        selection.sample(.cancelled)
        selection.sample(.ended(cancelled.0, cancelled.1))
        let before = await bot.requests.count
        XCTAssertEqual(before, 0)
        let (valid,target) = try start()
        selection.sample(.ended(valid, target))
        let request = try await bot.get(0)
        selection.sample(.ended(valid, target))
        XCTAssertEqual(session.record.cards.items.count, 1)
        XCTAssertEqual(session.record.cards[request.cardID]?.highlight, .yellow)
        let count = await bot.requests.count
        XCTAssertEqual(count, 1)
        try await resolve(request, with: "已确认", session: session)
        await session.flush()
    }
}
