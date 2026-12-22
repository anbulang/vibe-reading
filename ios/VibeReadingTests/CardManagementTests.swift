import XCTest
@testable import VibeReading

@MainActor
final class CardManagementTests: XCTestCase {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var books: URL { root.appending(path: "Books") }

    private func setupCard(in session: ReaderSession) async throws -> UUID {
        let reader = try await testReader(in: root, session: session)
        reader.stop()
        session.controller = nil
        let book = try XCTUnwrap(session.book?.id)
        return try XCTUnwrap(session.apply(.mark(.green), to: CardSample.anchor(page: 0, book: book)))
    }

    func testCardPaletteCanUnmarkWhileWritingWithoutChangingTools() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        session.tools.choose(.pencil)
        session.removeHighlight(id)
        XCTAssertNil(session.record.cards[id])
        XCTAssertEqual(session.tools.current, .pencil)
        await session.flush()
    }

    func testClearingLastNoteOnUnmarkedCardStillOffersWholeCardDeletion() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        XCTAssertEqual(session.record.cards[id]?.menuState.deleteTitle, "删除标记")
        session.editCard(id, title: "", note: "待核对")
        session.removeHighlight(id)
        session.editCard(id, title: "", note: "")
        let card = try XCTUnwrap(session.record.cards[id])
        XCTAssertNil(card.displayHighlight)
        XCTAssertFalse(card.hasDetails)
        XCTAssertEqual(card.menuState.deleteTitle, "删除整卡")
        session.deleteCard(id)
        XCTAssertNil(session.record.cards[id])
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[id], card)
        await session.flush()
    }

    func testUnmarkKeepsPersonalTextEvenWithoutConversationOrInk() throws {
        for field in ["customTitle", "note"] {
            var cards = ChapterCards()
            let id = cards.upsert(CardSample.anchor(), action: .mark(.green))
            let data = try JSONEncoder().encode(cards)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
            object["items"]?[0][field] = "自己的想法"
            let bytes = try JSONSerialization.data(withJSONObject: object)
            var loaded = try JSONDecoder().decode(ChapterCards.self, from: bytes)
            loaded.removeHighlight(id)
            XCTAssertNotNil(loaded[id], field)
            XCTAssertNil(loaded[id]?.displayHighlight)
        }
    }

    func testEditingOldCardPersistsPersonalTextAndDoesNotRewriteQuoteOrDraft() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let source = try XCTUnwrap(session.record.cards[id]?.source)
        session.activeCardID = id
        session.setDraft("问题草稿", cardID: id)
        await session.flush()
        let reopened = ReaderSession(root: books)
        await reopened.restore()
        XCTAssertEqual(reopened.record.cards[id]?.conversation.draft, "问题草稿")
        XCTAssertNil(reopened.record.cards[id]?.customTitle)
        XCTAssertNil(reopened.record.cards[id]?.note)
        reopened.editCard(id, title: "  窗口  ", note: " 第一行\n第二行  ")
        reopened.removeHighlight(id)
        await reopened.flush()
        let saved = ReaderSession(root: books)
        await saved.restore()
        let card = try XCTUnwrap(saved.record.cards[id])
        XCTAssertEqual(card.source, source)
        XCTAssertEqual(card.customTitle, "窗口")
        XCTAssertEqual(card.note, "第一行\n第二行")
        XCTAssertEqual(card.conversation.draft, "问题草稿")
        XCTAssertNil(card.displayHighlight)
        XCTAssertTrue(saved.record.isValid)
        saved.editCard(id, title: " ", note: "\n")
        saved.changeHighlight(.pink, on: id)
        XCTAssertEqual(saved.record.cards[id]?.displayHighlight, .pink)
        XCTAssertNil(saved.record.cards[id]?.customTitle)
        XCTAssertNil(saved.record.cards[id]?.note)
        await saved.flush()
    }

    func testDirectDeleteClosesConversationAndUndoRestoresOnlyThatCard() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let other = try XCTUnwrap(session.apply(.mark(.pink), to: CardSample.anchor(at: 50, page: 0, book: book)))
        let ink = try LassoSample.attachment(book: book)
        session.record.cards.update(id) {
            $0.attachments = [ink]
            $0.conversation.messages = [.init(role: .assistant, text: "一段解释")]
        }
        session.editCard(id, title: "标题", note: "自己的笔记")
        session.rememberList(top: id, offset: 12)
        session.openExplanation(cardID: id)
        session.setDraft("问题还没发", cardID: id)
        session.tools.activity = .editing
        let before = try XCTUnwrap(session.record.cards[id])
        session.deleteCard(id)
        XCTAssertNil(session.record.cards[id])
        XCTAssertEqual(session.sidebar, .cards)
        XCTAssertEqual(session.tools.activity, .idle)
        XCTAssertNotEqual(session.record.listPosition?.top, id)
        XCTAssertNotNil(session.removals.last)
        await session.flush()
        let afterDelete = ReaderSession(root: books)
        await afterDelete.restore()
        XCTAssertNil(afterDelete.record.cards[id])
        XCTAssertNil(afterDelete.removals.last)
        session.editCard(other, title: "之后改的", note: "别覆盖")
        session.undoRemoval()
        XCTAssertNil(session.removals.last)
        XCTAssertEqual(session.record.cards[id], before)
        XCTAssertEqual(session.record.cards[other]?.note, "别覆盖")
        XCTAssertEqual(session.sidebar, .cards)
        await session.flush()
        let restored = ReaderSession(root: books)
        await restored.restore()
        XCTAssertEqual(restored.record.cards[id], before)
        XCTAssertTrue(restored.record.isValid)
    }

    func testSequentialUnmarkAndDeleteUndoDoNotOverwriteNewDraftOrColor() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let plain = try XCTUnwrap(session.apply(.mark(.yellow), to: CardSample.anchor(at: 50, page: 0, book: book)))
        session.record.cards.update(id) {
            $0.conversation.messages = [.init(role: .assistant, text: "有解释")]
        }
        session.changeHighlight(.yellow, on: id)
        session.openExplanation(cardID: id)
        session.removeHighlight(id)
        session.setDraft("删除后写的草稿", cardID: id)
        session.removeHighlight(plain)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertNil(session.record.cards[plain])
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[plain]?.displayHighlight, .yellow)
        XCTAssertNil(session.record.cards[id]?.displayHighlight)
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[id]?.displayHighlight, .yellow)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "删除后写的草稿")
        session.removeHighlight(id)
        session.changeHighlight(.blue, on: id)
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[id]?.displayHighlight, .blue)
        await session.flush()
    }

    func testRemoveSingleAttachmentPromotesNextInkAndNeverErasesPageOrOtherCopies() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let a = try LassoSample.attachment(book: book), b = try LassoSample.attachment(92, book: book)
        let original = DrawingSample.make(1)
        _ = try await session.store.saveInk(original, for: a.page)
        session.record.cards = try AttachmentEditor.applying(.append(id, a), to: session.record.cards)
        session.record.cards = try AttachmentEditor.applying(.create(a), to: session.record.cards)
        let hand = try XCTUnwrap(session.chapterItems.first { $0.source.text == nil }?.id)
        session.record.cards = try AttachmentEditor.applying(.append(hand, b), to: session.record.cards)
        let originalSet = session.record.cards
        let first = try XCTUnwrap(originalSet[hand]?.attachments.first)
        let next = try XCTUnwrap(originalSet[hand]?.attachments.last)
        let textCopy = try XCTUnwrap(originalSet[id]?.attachments.first)
        session.removeAttachment(first.id, from: hand)
        XCTAssertEqual(session.record.cards[hand]?.attachments, [next])
        XCTAssertEqual(session.record.cards[hand]?.source, .ink(next.page, next.region))
        XCTAssertTrue(session.record.isValid)
        session.removeAttachment(next.id, from: hand)
        XCTAssertEqual(session.record.cards[hand]?.attachments, [next])
        XCTAssertEqual(session.record.cards[id]?.attachments, [textCopy])
        session.removeAttachment(textCopy.id, from: id)
        XCTAssertEqual(session.record.cards[id]?.attachments, [])
        session.undoRemoval()
        session.undoRemoval()
        XCTAssertEqual(session.record.cards, originalSet)
        session.deleteCard(hand)
        await session.flush()
        let restored = ReaderSession(root: books)
        await restored.restore()
        let onPage = try await restored.store.loadInk(a.page)
        XCTAssertEqual(onPage?.drawingData, original.drawingData)
        XCTAssertEqual(restored.record.cards[id]?.attachments, [textCopy])
        XCTAssertNil(restored.record.cards[hand])
    }

    func testDeleteWhilePendingNeverResurrectsOrAttachesStaleReply() async throws {
        let bot = ControlledExplanations()
        let session = ReaderSession(root: books, explanation: bot)
        let id = try await setupCard(in: session)
        session.openExplanation(cardID: id)
        let request = try await bot.get(0)
        session.deleteCard(id)
        session.receive(request, reply: "过期")
        XCTAssertNil(session.record.cards[id])
        session.undoRemoval()
        await bot.answer(request, with: "迟到的回答")
        session.receive(request, reply: "过期")
        let recovered = try XCTUnwrap(session.record.cards[id])
        XCTAssertNil(recovered.conversation.pendingID)
        XCTAssertTrue(recovered.conversation.failed)
        XCTAssertEqual(recovered.conversation.messages, [])
        session.openExplanation(cardID: id)
        session.retryExplanation(cardID: id)
        let retry = try await bot.get(1)
        XCTAssertNotEqual(request.requestID, retry.requestID)
        await bot.answer(retry, with: "重试成功")
        for _ in 0..<100 where session.record.cards[id]?.conversation.pendingID != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(session.record.cards[id]?.conversation.messages.map(\.text), ["重试成功"])
        await session.flush()
    }

    func testReadOnlySavingAndSwitchingBooksBlockUnrelatedActions() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let before = session.record.cards
        for phase in 0...4 {
            session.readOnly = phase == 0
            session.busy = phase == 1
            session.attachmentSaving = phase == 2
            session.tools.activity = phase == 3 ? .drawing : phase == 4 ? .lasso : .idle
            session.editCard(id, title: "无效", note: "无效")
            session.changeHighlight(.pink, on: id)
            session.removeHighlight(id)
            session.deleteCard(id)
            XCTAssertEqual(session.record.cards, before)
            XCTAssertNil(session.removals.last)
        }
        session.tools.activity = .idle
        session.deleteCard(id)
        let other = root.appending(path: "other.pdf")
        try SamplePDF.make(pages: 4).write(to: other)
        await session.load(other)
        XCTAssertNil(session.removals.last)
        session.undoRemoval()
        XCTAssertTrue(session.record.cards.items.isEmpty)
        await session.flush()
    }

    func testReselectBeforeUndoRetainsNewColorAndDeletedNotesWithoutDuplicates() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        session.editCard(id, title: "要找回的", note: "原备注")
        let text = try XCTUnwrap(session.record.cards[id]?.source.text)
        session.deleteCard(id)
        session.apply(.mark(.pink), to: text)
        session.undoRemoval()
        XCTAssertEqual(session.chapterItems.map(\.id), [id])
        XCTAssertEqual(session.record.cards[id]?.note, "原备注")
        XCTAssertEqual(session.record.cards[id]?.displayHighlight, .pink)
        XCTAssertTrue(session.record.isValid)
        await session.flush()
    }

    func testConflictingNewCardCannotBlockUndoOfAnEarlierDeletion() async throws {
        let session = ReaderSession(root: books)
        let a = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let anchor = CardSample.anchor(at: 55, page: 0, book: book)
        let b = try XCTUnwrap(session.apply(.mark(.green), to: anchor))
        session.editCard(b, title: "第二张", note: "原内容")
        session.deleteCard(a)
        session.deleteCard(b)
        let newID = try XCTUnwrap(session.apply(.mark(.pink), to: anchor))
        session.editCard(newID, title: "新标题", note: "新内容")
        session.undoRemoval()
        XCTAssertNil(session.record.cards[b])
        XCTAssertEqual(session.record.cards[newID]?.note, "新内容")
        XCTAssertNotNil(session.removals.last)
        session.undoRemoval()
        XCTAssertNotNil(session.record.cards[a])
        XCTAssertTrue(session.record.isValid)
        await session.flush()
    }

    func testNewColorSupersedesRedundantUnmarkInContinuousUndo() async throws {
        let session = ReaderSession(root: books)
        let a = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let anchor = CardSample.anchor(at: 55, page: 0, book: book)
        let b = try XCTUnwrap(session.apply(.mark(.green), to: anchor))
        session.editCard(b, title: "第二张", note: "原内容")
        session.deleteCard(a)
        session.removeHighlight(b)
        session.deleteCard(b)
        session.apply(.mark(.pink), to: anchor)
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[b]?.displayHighlight, .pink)
        session.undoRemoval()
        XCTAssertNotNil(session.record.cards[a])
        XCTAssertNil(session.removals.last)
        XCTAssertEqual(session.record.cards[b]?.note, "原内容")
        XCTAssertTrue(session.record.isValid)
        await session.flush()
    }

    func testUndoNeverReplacesAnOlderCardAdjustedIntoDeletedRange() async throws {
        let session = ReaderSession(root: books)
        let existing = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let ink = try LassoSample.attachment(book: book)
        session.record.cards.update(existing) { $0.attachments = [ink] }
        let target = CardSample.anchor(page: 0, text: "stride = 2", book: book)
        let removed = try XCTUnwrap(session.apply(.mark(.pink), to: target))
        session.removeAttachment(ink.id, from: existing)
        session.deleteCard(removed)
        XCTAssertTrue(session.adjustHighlight(existing, to: target))
        session.undoRemoval()
        XCTAssertEqual(session.chapterItems.map(\.id), [existing])
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[existing]?.attachments, [ink])
        XCTAssertTrue(session.record.isValid)
        await session.flush()
    }

    func testFailedFirstReplyRetriesOriginalQuoteAfterChangingRangeAndRestarting() async throws {
        let bot = ControlledExplanations()
        let session = ReaderSession(root: books, explanation: bot)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let changed = CardSample.anchor(page: 0, text: "stride = 2", book: book)
        session.openExplanation(cardID: id)
        let first = try await bot.get(0)
        await bot.answer(first, with: nil)
        for _ in 0..<100 where session.record.cards[id]?.conversation.pendingID != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(session.adjustHighlight(id, to: changed))
        await session.flush()
        let restored = ReaderSession(root: books, explanation: bot)
        await restored.restore()
        restored.openExplanation(cardID: id)
        restored.retryExplanation(cardID: id)
        let retry = try await bot.get(1)
        XCTAssertEqual(retry.quote, "stride")
        XCTAssertNil(retry.question)
        await bot.answer(retry, with: "针对最初的选段")
        for _ in 0..<100 where restored.record.cards[id]?.conversation.pendingID != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let card = try XCTUnwrap(restored.record.cards[id])
        XCTAssertEqual(card.source.text, changed)
        XCTAssertEqual(card.conversation.messages.first?.excerpt, "stride")
        await restored.flush()
    }

    func testCancelledFollowUpRetriesOriginalQuoteAfterUndoAndAdjustment() async throws {
        let bot = ControlledExplanations()
        let session = ReaderSession(root: books, explanation: bot)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        session.record.cards.update(id) { $0.conversation.messages = [.init(role: .assistant, text: "旧解答")] }
        session.openExplanation(cardID: id)
        session.setDraft("词的含义", cardID: id)
        session.sendFollowUp(cardID: id)
        let old = try await bot.get(0)
        session.deleteCard(id)
        await bot.answer(old, with: "过期")
        session.undoRemoval()
        XCTAssertTrue(session.adjustHighlight(id, to: CardSample.anchor(page: 0, text: "stride = 3", book: book)))
        session.openExplanation(cardID: id)
        session.retryExplanation(cardID: id)
        let retry = try await bot.get(1)
        XCTAssertEqual(retry.quote, "stride")
        XCTAssertEqual(retry.question, "词的含义")
        await bot.answer(retry, with: "旧问题的正确回答")
        for _ in 0..<100 where session.record.cards[id]?.conversation.pendingID != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(session.record.cards[id]?.conversation.messages.map(\.text), ["旧解答", "词的含义", "旧问题的正确回答"])
        await session.flush()
    }

    func testFailedDeleteAndUndoRetryOnlyWriteLatestState() async throws {
        let flag = root.appending(path: "fail")
        let session = ReaderSession(root: books, writer: { data, url in
            if FileManager.default.fileExists(atPath: flag.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        })
        let id = try await setupCard(in: session)
        session.editCard(id, title: "保留", note: "原备注")
        await session.flush()
        let book = try XCTUnwrap(session.book?.id)
        try Data().write(to: flag)
        session.deleteCard(id)
        await session.flush()
        XCTAssertTrue(session.saveFailed)
        let old = try await session.store.loadRecord(book)
        XCTAssertEqual(old?.cards[id]?.note, "原备注")
        session.undoRemoval()
        session.editCard(id, title: "保留", note: "已恢复")
        await session.flush()
        try FileManager.default.removeItem(at: flag)
        await session.retry()
        let result = try await session.store.loadRecord(book)
        XCTAssertFalse(session.saveFailed)
        XCTAssertEqual(result?.cards[id]?.note, "已恢复")
    }

    func testRemovalExpiresAndCannotBeUndoneAfterTheWindow() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        session.deleteCard(id)
        XCTAssertNotNil(session.removals.last)
        try await Task.sleep(for: .seconds(10.2))
        XCTAssertNil(session.removals.last)
        session.undoRemoval()
        XCTAssertTrue(session.record.cards.items.isEmpty)
        await session.flush()
    }

    func testAdjustingAnOldCardPreservesInkAndRecordsOriginalConversationSource() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let copy = try LassoSample.attachment(book: book)
        session.editCard(id, title: "步长", note: "改变起点")
        session.record.cards.update(id) {
            $0.attachments = [copy]
            $0.conversation.messages = [.init(role: .assistant, text: "原始回答")]
            $0.conversation.draft = "接着问"
        }
        let next = CardSample.anchor(page: 0, text: "stride = 2", book: book)
        XCTAssertTrue(session.adjustHighlight(id, to: next))
        session.openExplanation(cardID: id)
        session.sendFollowUp(cardID: id)
        for _ in 0..<100 where session.record.cards[id]?.conversation.pendingID != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        await session.flush()
        let restored = ReaderSession(root: books)
        await restored.restore()
        let card = try XCTUnwrap(restored.record.cards[id])
        XCTAssertEqual(card.source.text, next)
        XCTAssertEqual(card.customTitle, "步长")
        XCTAssertEqual(card.note, "改变起点")
        XCTAssertEqual(card.attachments, [copy])
        XCTAssertEqual(card.conversation.messages.compactMap(\.excerpt), ["stride", "stride = 2"])
        XCTAssertEqual(card.conversation.messages.first?.text, "原始回答")
        XCTAssertEqual(card.displayHighlight, .green)
        XCTAssertEqual(restored.chapterItems.map(\.id), [id])
    }

    func testOldRangeConflictOtherPagesAndWrongBooksLeaveBothCardsIntact() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let conflict = CardSample.anchor(at: 55, page: 0, book: book)
        session.apply(.mark(.pink), to: conflict)
        let before = session.record.cards
        XCTAssertFalse(session.adjustHighlight(id, to: conflict))
        XCTAssertFalse(session.adjustHighlight(id, to: CardSample.anchor(page: 1, book: book)))
        XCTAssertFalse(session.adjustHighlight(id, to: CardSample.anchor(page: 0, book: "other")))
        XCTAssertEqual(session.record.cards, before)
        XCTAssertTrue(session.record.isValid)
        await session.flush()
    }

    func testRestoringAttachmentKeepsLaterEditsIncludingDraft() async throws {
        let session = ReaderSession(root: books)
        let id = try await setupCard(in: session)
        let book = try XCTUnwrap(session.book?.id)
        let copy = try LassoSample.attachment(book: book)
        session.record.cards.update(id) { $0.attachments = [copy] }
        session.removeAttachment(copy.id, from: id)
        session.editCard(id, title: "后来写的", note: "新想法")
        session.record.cards.update(id) { $0.conversation.draft = "还没发" }
        session.undoRemoval()
        let card = try XCTUnwrap(session.record.cards[id])
        XCTAssertEqual(card.attachments, [copy])
        XCTAssertEqual(card.customTitle, "后来写的")
        XCTAssertEqual(card.conversation.draft, "还没发")
        XCTAssertTrue(session.record.isValid)
        await session.flush()
    }
}
