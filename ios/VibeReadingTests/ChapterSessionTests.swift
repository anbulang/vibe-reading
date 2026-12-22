import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ChapterSessionTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    func testSplitKeepsOriginalPDFViewportAndAllCardData() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let pdf = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(pdf.page(at: 0))
        reader.pdf.scaleFactor = reader.fitScale * 1.4
        reader.pdf.layoutDocumentView()
        reader.go(toPage: 0)
        let first = try XCTUnwrap(session.apply(.mark(.green), to: CardSample.anchor(page: 0, book: book.id)))
        let second = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 1, book: book.id)))
        let copy = try LassoSample.attachment(book: book.id)
        session.record.cards.update(second) {
            $0.note = "我自己的例子"
            $0.attachments = [copy]
            $0.conversation.append(.assistant, text: "旧回复", quote: $0.source.text?.quote)
        }
        session.openExplanation(cardID: second)
        session.setDraft("明天再看", cardID: second)
        let key = PageKey(bookID: book.id, index: 1)
        let ink = DrawingSample.make(1)
        _ = try await session.store.saveInk(ink, for: key)
        await session.flush()
        let before = session.record.cards
        let scale = reader.pdf.scaleFactor
        let frame = reader.pdf.convert(page.bounds(for: .cropBox), from: page)
        let position = session.record.position
        let original = try Data(contentsOf: book.url)
        XCTAssertEqual(session.chapterItems.map(\.id), [first, second])
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "独立阅读", firstPage: 2), at: 0)
        XCTAssertEqual(session.chapterItems.map(\.id), [first, second])
        try await session.saveChapters(draft)
        reader.open(try XCTUnwrap(session.book))
        XCTAssertTrue(reader.pdf.document === pdf)
        XCTAssertEqual(reader.pdf.scaleFactor, scale, accuracy: 0.001)
        XCTAssertEqual(reader.pdf.convert(page.bounds(for: .cropBox), from: page), frame)
        XCTAssertEqual(session.record.position, position)
        XCTAssertEqual(session.page, 0)
        XCTAssertNil(session.activeCardID)
        XCTAssertNil(session.focusedCardID)
        XCTAssertTrue(session.showsSidebar)
        XCTAssertEqual(session.chapterItems.map(\.id), [first])
        XCTAssertEqual(session.cards(inChapterAt: key).map(\.id), [second])
        XCTAssertTrue(session.cards(inChapterAt: .init(bookID: "other", index: 1)).isEmpty)
        XCTAssertEqual(session.record.cards, before)
        let inkAfter = try await session.store.loadInk(key)
        XCTAssertEqual(inkAfter?.drawingData, ink.drawingData)
        XCTAssertEqual(try Data(contentsOf: book.url), original)
        reader.go(toPage: 1)
        XCTAssertEqual(session.chapter?.title, "独立阅读")
        XCTAssertEqual(session.chapterItems.first?.attachments.first, copy)
        session.openExplanation(cardID: second)
        XCTAssertEqual(session.record.cards[second]?.conversation.draft, "明天再看")
        XCTAssertEqual(session.record.cards[second]?.conversation.messages.count, 1)
        await session.flush()
        let restored = ReaderSession(root: root.appending(path: "Books"))
        await restored.restore()
        XCTAssertEqual(restored.book?.chapters, draft.chapters)
        XCTAssertEqual(restored.record.cards, before)
    }

    func testMergeAndRenameKeepCurrentConversationAndResetRefilters() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: CardSample.anchor(page: 0, book: book.id)))
        let another = session.record.cards.upsert(CardSample.anchor(page: 2, book: book.id), action: .mark(.pink))
        session.record.cards.update(id) { $0.conversation.draft = "等一等" }
        session.record.cards.update(id) { $0.conversation.append(.reader, text: "问题", quote: nil) }
        session.openExplanation(cardID: id)
        var draft = ChapterDraft(book: book)
        try draft.apply(.mergeNext, at: 0)
        try draft.apply(.update(title: "合在一起", firstPage: 1), at: 0)
        try await session.saveChapters(draft)
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.focusedCardID, id)
        XCTAssertEqual(session.chapterItems.map(\.id), [id, another])
        XCTAssertEqual(session.chapter?.title, "合在一起")
        var reset = ChapterDraft(book: try XCTUnwrap(session.book))
        reset.reset()
        try await session.saveChapters(reset)
        XCTAssertEqual(session.chapterItems.map(\.id), [id])
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "等一等")
        XCTAssertEqual(session.book?.chapters, book.automaticChapters)
    }

    func testBusyOrStaleEditCannotPublishOrClearFocus() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: CardSample.anchor(page: 1, book: book.id)))
        session.focus(on: id, reveal: true)
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "试拆", firstPage: 2), at: 0)
        for activity in [PenActivity.drawing, .lasso] {
            session.tools.activity = activity
            do {
                try await session.saveChapters(draft)
                XCTFail("书写或套索时不可调整章节")
            } catch { }
            XCTAssertEqual(session.book?.chapters, book.chapters)
        }
        session.tools.activity = .idle
        session.readOnly = true
        XCTAssertFalse(session.canManageChapters)
        session.readOnly = false
        session.attachmentSaving = true
        XCTAssertFalse(session.canManageChapters)
        session.attachmentSaving = false
        let other = try await session.library.saveChapters(draft, for: book)
        do {
            try await session.saveChapters(draft)
            XCTFail("过期草稿不能替换当前会话目录")
        } catch { }
        XCTAssertEqual(session.book?.chapters, book.chapters)
        XCTAssertEqual(session.focusedCardID, id)
        XCTAssertNotEqual(other.chapters, session.book?.chapters)
        XCTAssertTrue(session.canNavigate)
    }

    func testDamagedChapterFileLeavesAnnotationsEditable() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let book = try XCTUnwrap(reader.session.book)
        let file = book.url.deletingLastPathComponent().appending(path: "chapters.json")
        let bytes = Data("broken".utf8)
        try bytes.write(to: file)
        let session = ReaderSession(root: root.appending(path: "Books"))
        await session.restore()
        XCTAssertEqual(session.book?.chapters, book.automaticChapters)
        XCTAssertNotNil(session.message)
        XCTAssertFalse(session.canManageChapters)
        XCTAssertFalse(session.readOnly)
        XCTAssertNotNil(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: book.id)))
        await session.flush()
        XCTAssertFalse(session.saveFailed)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testReimportingCurrentBookRefreshesChaptersWithoutReloadingPDFOrLosingDraft() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let document = try XCTUnwrap(reader.pdf.document)
        let id = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 0, book: book.id)))
        session.record.cards.update(id) { $0.conversation.append(.reader, text: "问题", quote: nil) }
        session.openExplanation(cardID: id)
        session.setDraft("回头再问", cardID: id)
        var edit = ChapterDraft(book: book)
        try edit.apply(.update(title: "新目录", firstPage: 1), at: 0)
        let latest = try await session.library.saveChapters(edit, for: book)
        await session.load(root.appending(path: "demo.pdf"))
        reader.open(try XCTUnwrap(session.book))
        XCTAssertTrue(reader.pdf.document === document)
        XCTAssertEqual(session.book?.chapterRevision, latest.chapterRevision)
        XCTAssertEqual(session.chapter?.title, "新目录")
        XCTAssertEqual(session.activeCardID, id)
        XCTAssertEqual(session.record.cards[id]?.conversation.draft, "回头再问")
    }

    func testCrossBoundaryLassoShowsCommittedCardWithoutMovingPDF() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "第二页", firstPage: 2), at: 0)
        try await session.saveChapters(draft)
        let key = PageKey(bookID: book.id, index: 1)
        let drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        session.tools.choose(.pen)
        let frame = reader.pdf.convert(page.bounds(for: .cropBox), from: page)

        for operation in 0...2 {
            // 上一页仍是 PDFKit 当前页，笔落在下方可见的下一页。
            session.focus(on: nil)
            XCTAssertEqual(session.page, 0)
            session.beginLasso()
            session.finishLoop(drawing: drawing, polygon: LassoSample.square, page: key, geometry: LassoSample.geometry)
            let copy = try XCTUnwrap(session.attachmentPreview)
            XCTAssertTrue(session.chapterItems.isEmpty)
            if operation == 0 {
                try await session.commitAttachment(.create(copy))
            } else {
                let card = try XCTUnwrap(session.cards(inChapterAt: key).first)
                if operation == 1 {
                    try await session.commitAttachment(.append(card.id, copy))
                } else {
                    let target = try XCTUnwrap(card.attachments.first?.id)
                    try await session.commitAttachment(.replace(card.id, target, copy))
                }
                XCTAssertEqual(session.chapterItems.first?.id, card.id)
            }
            XCTAssertEqual(session.page, 0, "侧栏显示圈选页的卡片，不能把书写和撤销都转到邻页")
            XCTAssertTrue(reader.pdf.currentPage === page)
            XCTAssertEqual(session.chapter?.pages, 0..<1)
            XCTAssertEqual(session.cardChapter?.title, "第二页")
            XCTAssertEqual(session.chapterItems.first?.attachments.count, operation == 0 ? 1 : 2)
            XCTAssertTrue(session.showsSidebar)
            XCTAssertEqual(reader.pdf.convert(page.bounds(for: .cropBox), from: page), frame)
        }
        await session.flush()
    }

    func testSplitInvalidatesCrossChapterCopyAndAllowsRetryOnNewCard() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let id = try XCTUnwrap(session.apply(.mark(.green), to: CardSample.anchor(page: 0, book: book.id)))
        let target = AttachmentTarget(try XCTUnwrap(session.record.cards[id]))
        session.focus(on: id, origin: .cardSource(target))
        let key = PageKey(bookID: book.id, index: 1)
        let drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        session.tools.choose(.pen)
        session.beginLasso()
        session.finishLoop(drawing: drawing, polygon: LassoSample.square, page: key, geometry: LassoSample.geometry)
        XCTAssertEqual(session.quickCopyTarget, target)
        session.cancelAttachment()
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "新章", firstPage: 2), at: 0)
        try await session.saveChapters(draft)
        session.beginLasso()
        session.finishLoop(drawing: drawing, polygon: LassoSample.square, page: key, geometry: LassoSample.geometry)
        let copy = try XCTUnwrap(session.attachmentPreview)
        XCTAssertNil(session.quickCopyTarget)
        for suggestion in [target, nil] {
            do {
                try await session.commitAttachment(.append(id, copy), suggestion: suggestion)
                XCTFail("手选和快捷复制都不得跨越保存后的章节边界")
            } catch LibraryError.damaged { }
            XCTAssertEqual(session.attachmentPreview, copy)
            XCTAssertEqual(session.record.cards[id]?.attachments, [])
        }
        try await session.commitAttachment(.create(copy))
        XCTAssertEqual(session.page, 0)
        XCTAssertEqual(session.cardChapter?.title, "新章")
        XCTAssertEqual(session.chapterItems.map(\.source.page), [key])
        XCTAssertEqual(session.record.cards.items.count, 2)
        await session.flush()
    }

    func testFailedCrossBoundaryAttachmentKeepsOriginalChapterAndPreview() async throws {
        let session = ReaderSession(root: root.appending(path: "Books"), writer: { data, url in
            if url.lastPathComponent == "reader.json",
               try !JSONDecoder().decode(ReaderRecord.self, from: data).cards.items.isEmpty {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try AtomicFiles.write(data, to: url)
        })
        let reader = try await testReader(in: root, session: session)
        defer { reader.stop() }
        let book = try XCTUnwrap(session.book)
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "第二页", firstPage: 2), at: 0)
        try await session.saveChapters(draft)
        let key = PageKey(bookID: book.id, index: 1)
        session.tools.choose(.pen)
        session.beginLasso()
        session.finishLoop(drawing: PKDrawing(strokes: [DrawingSample.stroke()]), polygon: LassoSample.square,
                           page: key, geometry: LassoSample.geometry)
        let preview = try XCTUnwrap(session.attachmentPreview)
        do {
            try await session.commitAttachment(.create(preview))
            XCTFail("磁盘满时不能发布新卡或切换章节")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertEqual(session.page, 0)
        XCTAssertFalse(session.showsSidebar)
        XCTAssertEqual(session.attachmentPreview, preview)
    }
}
