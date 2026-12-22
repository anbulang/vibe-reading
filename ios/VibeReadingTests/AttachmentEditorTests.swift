import XCTest
import PencilKit
import PDFKit
@testable import VibeReading

@MainActor
final class AttachmentEditorTests: XCTestCase {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func mark(_ phrase: String, on index: Int, in reader: ReaderController) throws -> UUID {
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: index))
        let word = try XCTUnwrap(doc.findString(phrase, withOptions: []).first { $0.pages.first === page })
        let anchor = try XCTUnwrap(reader.selection.anchor(from: word, in: doc, bookID: XCTUnwrap(reader.bookID)))
        return try XCTUnwrap(reader.session.apply(.mark(.yellow), to: anchor))
    }

    private func preview(on index: Int, in session: ReaderSession) throws -> InkAttachment {
        let page = PageKey(bookID: try XCTUnwrap(session.book?.id), index: index)
        session.tools.choose(.pencil)
        session.beginLasso()
        let drawing = PKDrawing(strokes: [DrawingSample.stroke(), DrawingSample.stroke(y: 48), DrawingSample.stroke(y: 210)])
        session.finishLoop(drawing: drawing, polygon: LassoSample.square, page: page, geometry: LassoSample.geometry)
        return try XCTUnwrap(session.attachmentPreview)
    }

    func testQuickCopyAcrossPagesUsesLocatedCardAppendsAndRevealsWithoutMovingPDF() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let id = try mark("stride", on: 2, in: reader)
        let other = try mark("stride", on: 3, in: reader)
        let original = try InkAttachment.copy(from: PKDrawing(strokes: [DrawingSample.stroke()]),
                                               indices: IndexSet(integer: 0),
                                               page: PageKey(bookID: XCTUnwrap(session.book?.id), index: 2),
                                               geometry: LassoSample.geometry)
        session.record.cards.update(id) {
            $0.customTitle = "我的标题"
            $0.conversation.draft = "保留这个问题"
            $0.attachments = [original]
        }
        reader.locateCard(id, collapseSidebar: true)
        reader.go(toPage: 3)
        let copy = try preview(on: 3, in: session)
        XCTAssertEqual(session.attachmentStrokeCount, 2)
        let suggestion = try XCTUnwrap(session.quickCopyTarget)
        XCTAssertEqual(suggestion.id, id)
        XCTAssertEqual(suggestion.label, "第 3 页 · stride")
        XCTAssertEqual(session.record.cards[id]?.attachments, [original])
        try await session.commitAttachment(.append(id, copy), suggestion: suggestion)
        let card = try XCTUnwrap(session.record.cards[id])
        XCTAssertEqual(card.attachments.count, 2)
        XCTAssertEqual(card.attachments.first, original)
        XCTAssertEqual(card.attachments.last?.page.index, 3)
        XCTAssertEqual(card.attachments.last?.drawingData, copy.drawingData)
        XCTAssertNotEqual(card.attachments.last?.id, copy.id)
        XCTAssertEqual(card.conversation.draft, "保留这个问题")
        XCTAssertEqual(session.record.cards[other]?.attachments, [])
        XCTAssertEqual(session.tools.current, .pencil)
        XCTAssertTrue(session.showsSidebar)
        XCTAssertEqual(session.page, 3)
        XCTAssertEqual(session.focusedCardID, id)
        XCTAssertEqual(session.cardReveal?.id, id)
        XCTAssertEqual(session.attachmentStrokeCount, 0)
        let saved = try await session.store.loadRecord(copy.page.bookID)
        XCTAssertEqual(saved?.cards[id], card)
        XCTAssertEqual(saved?.listPosition?.top, id)
        _ = try preview(on: 3, in: session)
        XCTAssertNil(session.quickCopyTarget, "完成一次复制后不再猜测下次的去向")
        session.cancelAttachment()
        await session.flush()
    }

    func testQuickCopyRejectsAutomaticFocusAmbiguityOtherChaptersAndGoneTargets() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let id = try mark("stride", on: 2, in: reader)
        reader.go(toPage: 2)
        session.focusMark(id, existing: false)
        _ = try preview(on: 2, in: session)
        XCTAssertNil(session.quickCopyTarget)
        session.cancelAttachment()
        reader.locateCard(id, collapseSidebar: false)
        _ = try preview(on: 1, in: session)
        XCTAssertNil(session.quickCopyTarget)
        session.cancelAttachment()
        reader.go(toPage: 4)
        reader.go(toPage: 2)
        _ = try preview(on: 2, in: session)
        XCTAssertNil(session.quickCopyTarget)
        session.cancelAttachment()
        reader.locateCard(id, collapseSidebar: false)
        let copy = try preview(on: 2, in: session)
        let target = try XCTUnwrap(session.quickCopyTarget)
        let duplicate = session.record.cards.upsert(CardSample.anchor(at: 510, page: 2, book: copy.page.bookID),
                                                     action: .mark(.yellow))
        XCTAssertNotEqual(id, duplicate)
        XCTAssertNil(session.quickCopyTarget)
        do {
            try await session.commitAttachment(.append(id, copy), suggestion: target)
            XCTFail("出现同页同文的卡片后，应让读者重新选择")
        } catch {}
        XCTAssertTrue(session.record.cards[id]?.attachments.isEmpty == true)
        XCTAssertEqual(session.attachmentPreview, copy)
        session.record.cards.remove(duplicate)
        session.record.cards.remove(id)
        XCTAssertNil(session.quickCopyTarget)
        do {
            try await session.commitAttachment(.append(id, copy), suggestion: target)
            XCTFail("卡片消失后不能自动另建或选取另一张卡")
        } catch {}
        XCTAssertTrue(session.record.cards.items.isEmpty)
        session.cancelAttachment()
        await session.flush()
    }

    func testQuickCopyRequiresNewLocationAfterAdjustingTheSameCard() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let id = try mark("The targets", on: 0, in: reader)
        reader.locateCard(id, collapseSidebar: false)
        let doc = try XCTUnwrap(reader.pdf.document)
        let selected = try XCTUnwrap(doc.findString("The targets are shifted", withOptions: []).first)
        let book = try XCTUnwrap(reader.bookID)
        let revised = try XCTUnwrap(reader.selection.anchor(from: selected, in: doc, bookID: book))
        XCTAssertTrue(session.adjustHighlight(id, to: revised))
        _ = try preview(on: 0, in: session)
        XCTAssertNil(session.quickCopyTarget, "同一张卡改了范围，不能再沿用刚才的原文定位")
        session.cancelAttachment()
        reader.locateCard(id, collapseSidebar: false)
        _ = try preview(on: 0, in: session)
        XCTAssertEqual(session.quickCopyTarget?.id, id)
        session.cancelAttachment()

        session.tools.choose(.select)
        var uncertain = CardSample.anchor(at: 420, page: 0, book: book)
        uncertain.needsReview = true
        XCTAssertTrue(session.adjustHighlight(id, to: uncertain))
        let copy = try preview(on: 0, in: session)
        XCTAssertNil(session.quickCopyTarget)
        let changed = AttachmentTarget(try XCTUnwrap(session.record.cards[id]))
        do {
            try await session.commitAttachment(.append(id, copy), suggestion: changed)
            XCTFail("重新构造当前卡片的按钮不能绕过来源核对")
        } catch {}
        XCTAssertEqual(session.attachmentPreview, copy)
        XCTAssertEqual(session.record.cards[id]?.attachments.count, 0)
        session.cancelAttachment()
        await session.flush()
    }

    func testQuickCopyExpiresWhenRemovingTheLocatedInkSource() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(reader.bookID)
        let first = try LassoSample.attachment(45, book: book)
        let second = try LassoSample.attachment(80, book: book)
        var sameRegion = second
        sameRegion.id = UUID()
        var card = ReadingCard(id: UUID(), source: .ink(first.page, first.region))
        card.attachments = [first, second, sameRegion]
        session.record.cards.insert(card)
        reader.locateCard(card.id, collapseSidebar: false)
        session.removeAttachment(first.id, from: card.id)
        XCTAssertEqual(session.record.cards[card.id]?.source, .ink(second.page, second.region))
        _ = try preview(on: 0, in: session)
        XCTAssertNil(session.quickCopyTarget, "首份手写已更换，旧定位应当失效")
        session.cancelAttachment()
        reader.locateCard(card.id, collapseSidebar: false)
        session.removeAttachment(second.id, from: card.id)
        _ = try preview(on: 0, in: session)
        XCTAssertNil(session.quickCopyTarget, "即使两份副本在同一位置，移除刚定位的附件也要重新选卡")
        session.cancelAttachment()
        reader.locateCard(card.id, collapseSidebar: false)
        let copy = try preview(on: 0, in: session)
        let suggestion = try XCTUnwrap(session.quickCopyTarget)
        try await session.commitAttachment(.append(card.id, copy), suggestion: suggestion)
        XCTAssertEqual(session.record.cards[card.id]?.attachments.first, sameRegion)
        XCTAssertEqual(session.record.cards[card.id]?.attachments.count, 2)
        await session.flush()
    }

    func testCrossPageAppendAtChapterBoundaryFollowsVisibleLassoPage() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session, pdf = reader.pdf
        let id = try mark("The targets", on: 0, in: reader)
        let doc = try XCTUnwrap(pdf.document)
        let source = try XCTUnwrap(doc.page(at: 1))
        let current = try XCTUnwrap(doc.page(at: 2))
        pdf.go(to: PDFDestination(page: source, at: CGPoint(x: 0, y: 100)))
        pdf.layoutIfNeeded()
        try await waitForCurrentPage(current, in: reader)
        XCTAssertTrue(pdf.currentPage === current)
        XCTAssertTrue(pdf.visiblePages.contains { $0 === source })
        XCTAssertFalse(pdf.visiblePages.contains { doc.index(for: $0) == 0 })
        let copy = try preview(on: 1, in: session)
        try await session.commitAttachment(.append(id, copy))
        reader.captureState()
        XCTAssertEqual(session.page, 2, "侧栏跟随目标卡不能改变正文页码")
        XCTAssertEqual(session.focusedCardID, id)
        XCTAssertEqual(session.chapterItems.map(\.id), [id])
        XCTAssertEqual(session.record.cards[id]?.attachments.first?.page.index, 1)

        // 在页缝处来回滚动会改变主要可见页，圈选页始终还在屏幕上。
        pdf.go(to: PDFDestination(page: source, at: CGPoint(x: 0, y: 380)))
        pdf.layoutIfNeeded()
        try await waitForCurrentPage(source, in: reader)
        XCTAssertEqual(session.page, 1)
        pdf.go(to: PDFDestination(page: source, at: CGPoint(x: 0, y: 100)))
        pdf.layoutIfNeeded()
        try await waitForCurrentPage(current, in: reader)
        reader.captureState()
        XCTAssertEqual(session.page, 2)
        XCTAssertTrue(pdf.visiblePages.contains { $0 === source })
        XCTAssertEqual(session.focusedCardID, id)

        pdf.go(to: PDFDestination(page: current, at: CGPoint(x: 0, y: 660)))
        pdf.layoutIfNeeded()
        reader.captureState()
        XCTAssertFalse(pdf.visiblePages.contains { $0 === source })
        XCTAssertEqual(session.page, 2)
        XCTAssertNil(session.focusedCardID)
        XCTAssertTrue(session.chapterItems.isEmpty, "滚离圈选页后恢复当前章")
        await session.flush()
    }

    func testQuickCopyCannotUsePreviousTargetAfterChangingFocusOrReplaceAnAttachment() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let a = try mark("The targets", on: 0, in: reader)
        let b = try mark("window moves", on: 0, in: reader)
        let existing = try LassoSample.attachment(book: XCTUnwrap(session.book?.id))
        session.record.cards.update(a) { $0.attachments = [existing] }
        reader.locateCard(a, collapseSidebar: false)
        let copy = try preview(on: 0, in: session)
        let target = try XCTUnwrap(session.quickCopyTarget)
        for change: AttachmentChange in [.replace(a, existing.id, copy), .append(b, copy)] {
            do { try await session.commitAttachment(change, suggestion: target); XCTFail("快捷操作只能追加到所示卡片") }
            catch {}
        }
        session.focus(on: b)
        XCTAssertNil(session.quickCopyTarget)
        do { try await session.commitAttachment(.append(a, copy), suggestion: target); XCTFail("旧按钮不应提交") }
        catch {}
        XCTAssertEqual(session.record.cards[a]?.attachments, [existing])
        try await session.commitAttachment(.append(b, copy))
        XCTAssertEqual(session.record.cards[b]?.attachments.count, 1)
        XCTAssertEqual(session.cardReveal?.id, b)
        await session.flush()
    }

    func testUnreliableSourceAndMatchingTruncatedLabelsDoNotOfferQuickCopy() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book?.id)
        let unknown = try XCTUnwrap(session.apply(.mark(.yellow), to: CardSample.anchor(page: 0, book: book)))
        reader.locateCard(unknown, collapseSidebar: false)
        _ = try preview(on: 0, in: session)
        XCTAssertNil(session.quickCopyTarget, "找不到对应原文时不能提议此卡")
        session.cancelAttachment()
        session.tools.choose(.select)
        let source = try mark("The targets are shifted by one token.", on: 0, in: reader)
        reader.locateCard(source, collapseSidebar: false)
        let copy = try preview(on: 0, in: session)
        let target = try XCTUnwrap(session.quickCopyTarget)
        let other = CardSample.anchor(at: 440, page: 0, text: "The targets are shifted by two tokens.", book: book)
        let second = session.record.cards.upsert(other, action: .mark(.pink))
        XCTAssertNil(session.quickCopyTarget)
        session.record.cards.remove(second)
        session.attachmentPreview = try LassoSample.attachment(book: "another")
        XCTAssertNil(session.quickCopyTarget)
        do { try await session.commitAttachment(.append(source, copy), suggestion: target); XCTFail("不能提交旧预览") }
        catch {}
        XCTAssertTrue(session.record.cards[source]?.attachments.isEmpty == true)
        session.cancelAttachment()
        await session.flush()
    }

    func testLiveLayerLassoUsesOriginalCanvasCoordinates() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let pdf = reader.pdf
        let page = try XCTUnwrap(pdf.document?.page(at: 0))
        let layer = try XCTUnwrap(reader.overlays.pdfView(pdf, overlayViewFor: page) as? InkCanvas)
        if layer.superview == nil {
            layer.frame = pdf.convert(page.bounds(for: .cropBox),from: page)
            pdf.addSubview(layer)
        }
        session.tools.choose(.pencil)
        reader.refreshTools()
        for _ in 0..<100 where !layer.canvas.isDrawingEnabled {
            layer.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(layer.canvas.isDrawingEnabled)
        layer.canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(), DrawingSample.stroke(y: 230)])
        let before = layer.canvas.drawing
        session.beginLasso()
        let overlay = try XCTUnwrap(layer.subviews.compactMap { $0 as? LassoOverlay }.first)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertFalse(layer.canvas.isDrawingEnabled)
        let empty = UUID()
        overlay.sample(.began(empty, CGPoint(x: 4, y: 4), 0, nil))
        overlay.sample(.moved(empty, CGPoint(x: 16, y: 4), 5, nil))
        overlay.sample(.moved(empty, CGPoint(x: 16, y: 16), 10, nil))
        overlay.sample(.ended(empty, CGPoint(x: 4, y: 4)))
        XCTAssertNil(session.attachmentPreview)
        XCTAssertEqual(session.tools.current, .lasso)
        XCTAssertEqual(session.tools.activity, .idle)
        XCTAssertFalse(layer.canvas.isDrawingEnabled)
        XCTAssertFalse(overlay.isHidden)
        XCTAssertTrue(overlay.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.allSatisfy { $0.path == nil } == true)
        // 模拟原画布投影到缩放后的显示层，套索输入仍按屏幕上显示的坐标给出。
        layer.canvas.transform = layer.canvas.transform.scaledBy(x: 1.7, y: 1.7)
        let id = UUID()
        let points = LassoSample.square.map { layer.canvas.convert($0, to: overlay) }
        overlay.sample(.began(id,points[0],0,nil))
        for point in points.dropFirst() { overlay.sample(.moved(id,point,10,nil)) }
        overlay.sample(.ended(id,points[0]))
        let selected = try XCTUnwrap(session.attachmentPreview)
        XCTAssertNil(session.toast)
        XCTAssertEqual(try PKDrawing(data: selected.drawingData).strokes.count,1)
        XCTAssertEqual(layer.canvas.drawing, before)
        session.cancelAttachment()
        XCTAssertTrue(layer.canvas.isDrawingEnabled)
        XCTAssertTrue(overlay.isHidden)
        XCTAssertEqual(layer.canvas.drawing, before)
        await session.flush()
    }

    func testCancelledLoopDoesNotMutate() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        session.tools.choose(.pen)
        session.tools.color = .red
        let original = PKDrawing(strokes: [DrawingSample.stroke()])
        let page = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        session.beginLasso()
        XCTAssertEqual(session.tools.current, .lasso)
        session.finishLoop(drawing: original, polygon: LassoSample.square, page: page, geometry: LassoSample.geometry)
        XCTAssertNotNil(session.attachmentPreview)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        session.cancelAttachment()
        XCTAssertEqual(session.tools.current, .pen)
        XCTAssertEqual(session.tools.color, .red)
        XCTAssertNil(session.attachmentPreview)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertEqual(original.strokes.count, 1)
        session.beginLasso()
        session.finishLoop(drawing: original, polygon: [], page: page, geometry: LassoSample.geometry)
        XCTAssertNil(session.attachmentPreview)
        XCTAssertEqual(session.tools.current, .pen)
    }

    func testTwoCardsShareNoMutableInk() throws {
        var cards = ChapterCards()
        let a = cards.upsert(CardSample.anchor(page: 0, book: "test"), action: .mark(.blue))
        let b = cards.upsert(CardSample.anchor(at: 28, page: 0, book: "test"), action: .mark(.pink))
        cards.update(a) { $0.conversation.draft = "再想一下" }
        let first = try LassoSample.attachment()
        cards = try AttachmentEditor.applying(.append(a, first), to: cards)
        cards = try AttachmentEditor.applying(.append(a, LassoSample.attachment(91)), to: cards)
        cards = try AttachmentEditor.applying(.append(b, first), to: cards)
        let originalA = try XCTUnwrap(cards[a]), originalB = try XCTUnwrap(cards[b])
        let originalID = try XCTUnwrap(originalA.attachments.first?.id)
        XCTAssertNotEqual(originalID, originalB.attachments.first?.id)
        var source = try PKDrawing(data: first.drawingData)
        source.strokes = []
        XCTAssertEqual(source.strokes.count, 0)
        let replacement = try LassoSample.attachment(84)
        let result = try AttachmentEditor.applying(.replace(a,originalID,replacement),to: cards)
        let updatedA = try XCTUnwrap(result[a])
        XCTAssertEqual(updatedA.id, originalA.id)
        XCTAssertEqual(updatedA.attachments.first?.id, originalID)
        XCTAssertEqual(updatedA.attachments.first?.drawingData, replacement.drawingData)
        XCTAssertEqual(updatedA.attachments.last, originalA.attachments.last)
        XCTAssertEqual(updatedA.conversation, originalA.conversation)
        XCTAssertEqual(updatedA.source, originalA.source)
        XCTAssertEqual(result[b]?.attachments, originalB.attachments)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(result[b]?.attachments.first?.drawingData)).strokes.count, 1)
        XCTAssertThrowsError(try AttachmentEditor.applying(.replace(a, UUID(), replacement),to: cards))
        XCTAssertThrowsError(try AttachmentEditor.applying(.append(UUID(), replacement),to: cards))
        XCTAssertThrowsError(try AttachmentEditor.applying(.append(a, LassoSample.attachment(book: "wrong")),to: cards))
    }

    func testPartialStrokeAllowsAnotherLoopAndManualCancelRestoresPen() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        session.tools.choose(.pen)
        session.tools.color = .green
        session.beginLasso()
        let drawing = PKDrawing(strokes: [DrawingSample.stroke(x: 70)])
        session.tools.activity = .lasso
        session.finishLoop(drawing: drawing, polygon: LassoSample.square, page: page, geometry: LassoSample.geometry)
        XCTAssertNil(session.attachmentPreview)
        XCTAssertEqual(session.tools.current, .lasso)
        XCTAssertEqual(session.tools.activity, .idle)
        XCTAssertTrue(session.toast?.contains("完整笔画") == true)
        session.beginLasso()
        XCTAssertEqual(session.tools.current, .pen)
        XCTAssertEqual(session.tools.color, .green)
        XCTAssertNil(session.toast)
        XCTAssertTrue(session.record.cards.items.isEmpty)
    }

    func testManualAttachValidatesChapterAndKeepsPreviewOnInvalidDestination() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book?.id)
        let other = try XCTUnwrap(session.apply(.mark(.blue), to: CardSample.anchor(page: 2, book: book)))
        let copy = try LassoSample.attachment(book: book)
        session.attachmentPreview = copy
        do {
            try await session.commitAttachment(.append(other, copy))
            XCTFail("不能把当前章的手写挂到另一章")
        } catch {}
        XCTAssertEqual(session.record.cards[other]?.attachments, [])
        XCTAssertEqual(session.attachmentPreview, copy)
        XCTAssertNil(session.cardReveal)
        session.cancelAttachment()
        await session.flush()
    }

    func testNewHandwrittenCardSurvivesSourceEraseAndRelaunch() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book?.id)
        let original = try LassoSample.attachment(book: book)
        session.attachmentPreview = original
        try await session.commitAttachment(.create(original))
        XCTAssertNil(session.attachmentPreview)
        let card = try XCTUnwrap(session.record.cards.items.first)
        XCTAssertEqual(session.focusedCardID, card.id)
        XCTAssertEqual(session.cardReveal?.id, card.id)
        XCTAssertEqual(session.record.listPosition?.top, card.id)
        XCTAssertNil(card.source.text)
        XCTAssertEqual(card.source.page, original.page)
        XCTAssertEqual(card.source.region, original.region)
        _ = try await session.store.saveInk(DrawingSample.make(1), for: original.page)
        _ = try await session.store.saveInk(DrawingSample.make(2, empty: true), for: original.page)
        await session.flush()
        let other = ReaderSession(root: root.appending(path: "Books"))
        await other.restore()
        let restored = try XCTUnwrap(other.record.cards[card.id])
        XCTAssertEqual(restored.attachments.first?.drawingData,original.drawingData)
        let ink = try await other.store.loadInk(original.page)
        XCTAssertTrue(try PKDrawing(data: XCTUnwrap(ink?.drawingData)).strokes.isEmpty)
    }

    func testPreviewLocksThroughRetryAndOnlyReplacesTheConfirmedAttachment() async throws {
        let fail = root.appending(path: "fail")
        let retrying = root.appending(path: "retrying")
        let release = DispatchSemaphore(value: 0)
        let session = ReaderSession(root: root.appending(path: "Books")) { data, url in
            if url.pathExtension == "plist" {
                if FileManager.default.fileExists(atPath: fail.path) { throw CocoaError(.fileWriteOutOfSpace) }
                try Data().write(to: retrying)
                guard release.wait(timeout: .now() + 5) == .success else { throw CocoaError(.fileWriteUnknown) }
            }
            try AtomicFiles.write(data, to: url)
        }
        let reader = try await testReader(in: root, session: session)
        defer { release.signal(); reader.stop() }
        let a = try mark("The targets", on: 0, in: reader)
        let b = try mark("window moves", on: 0, in: reader)
        let oldA = try LassoSample.attachment(45, book: XCTUnwrap(reader.bookID))
        let oldB = try LassoSample.attachment(70, book: XCTUnwrap(reader.bookID))
        session.record.cards.update(a) { $0.attachments = [oldA] }
        session.record.cards.update(b) { $0.attachments = [oldB] }
        session.changed(immediate: true)
        try Data().write(to: fail)
        let token = session.ink.attach(oldA.page)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1), for: oldA.page, token: token))
        await session.flush()
        XCTAssertTrue(session.saveFailed)
        try FileManager.default.removeItem(at: fail)
        let copy = try preview(on: 0, in: session)
        let attempt = Task { try await session.commitAttachment(.replace(a, oldA.id, copy)) }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: retrying.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: retrying.path))
        XCTAssertTrue(session.attachmentSaving, "处理之前的保存失败时也要锁定确认的目标")
        guard session.attachmentSaving else { release.signal(); _ = try? await attempt.value; return }
        session.cancelAttachment()
        XCTAssertEqual(session.attachmentPreview, copy)
        do {
            try await session.commitAttachment(.replace(b, oldB.id, copy))
            XCTFail("提交期间不允许再次更换目标")
        } catch {}
        release.signal()
        try await attempt.value
        XCTAssertFalse(session.saveFailed)
        XCTAssertFalse(session.attachmentSaving)
        XCTAssertNil(session.attachmentPreview)
        XCTAssertEqual(session.record.cards[a]?.attachments.first?.drawingData, copy.drawingData)
        XCTAssertEqual(session.record.cards[a]?.attachments.first?.id, oldA.id)
        XCTAssertEqual(session.record.cards[b]?.attachments, [oldB])
        await session.flush()
    }

    func testFailedReplaceKeepsPreviousValue() async throws {
        let flag = root.appending(path: "fail")
        let session = ReaderSession(root: root.appending(path: "Books"), writer: { data, url in
            if FileManager.default.fileExists(atPath: flag.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        })
        let controller = try await testReader(in: root, session: session)
        defer { controller.stop() }
        let book = try XCTUnwrap(session.book?.id)
        for y: CGFloat in [42, 64] {
            let ink = try LassoSample.attachment(y,book: book)
            session.attachmentPreview = ink
            try await session.commitAttachment(.create(ink))
        }
        await session.flush()
        let previous = session.record.cards
        XCTAssertEqual(previous.items.count, 2)
        let card = try XCTUnwrap(previous.items.first)
        let target = try XCTUnwrap(card.attachments.first?.id)
        session.focus(on: nil)
        let ink = try LassoSample.attachment(80,book: book)
        session.attachmentPreview = ink
        try Data().write(to: flag)
        do { try await session.commitAttachment(.replace(card.id, target, ink)); XCTFail("必须报告失败") } catch {}
        XCTAssertEqual(session.record.cards,previous)
        XCTAssertNil(session.focusedCardID)
        XCTAssertNil(session.cardReveal)
        XCTAssertEqual(session.attachmentPreview?.id,ink.id)
        let afterFailure = try await session.store.loadRecord(book)
        XCTAssertEqual(afterFailure?.cards,previous)
        session.cancelAttachment()
        try FileManager.default.removeItem(at: flag)
        await session.retry()
        let afterRetry = try await session.store.loadRecord(book)
        XCTAssertEqual(afterRetry?.cards,previous)
        session.attachmentPreview = ink
        try await session.commitAttachment(.replace(card.id,target,ink))
        XCTAssertEqual(session.focusedCardID, card.id)
        XCTAssertEqual(session.cardReveal?.id, card.id)
        XCTAssertEqual(session.record.cards[card.id]?.attachments.first?.drawingData,ink.drawingData)
    }
}
