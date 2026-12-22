import XCTest
import PDFKit
@testable import VibeReading

@MainActor
private final class SelectionPan: UIPanGestureRecognizer {
    var phase: UIGestureRecognizer.State = .possible
    var point = CGPoint.zero
    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
    override func location(in view: UIView?) -> CGPoint { point }
}

@MainActor
private final class SelectionHold: UILongPressGestureRecognizer {
    var phase: UIGestureRecognizer.State = .possible
    var point = CGPoint.zero
    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
    override func location(in view: UIView?) -> CGPoint { point }
}

@MainActor
final class SelectionControllerTests: XCTestCase {
    // 用原文位置指定触点，避免将标题里的 window 当成正文中的同名词。
    private func tip(_ fragment: String, in reader: ReaderController, offset: Int = 0) throws -> CGPoint {
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let source = try XCTUnwrap(page.string) as NSString
        let match = source.range(of: fragment)
        let index = try XCTUnwrap((0..<match.length).contains(offset) ? match.location + offset : nil)
        let range = NSRange(location: index, length: 1)
        let character = try XCTUnwrap(page.selection(for: range))
        XCTAssertEqual(character.string, source.substring(with: range))
        let rect = reader.pdf.convert(character.bounds(for: page), from: page)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func pencilTap(_ point: CGPoint, on reader: ReaderController) {
        let token = UUID()
        reader.selection.sample(.began(token, point, 0, nil))
        reader.selection.sample(.ended(token, point))
    }

    private func fingerHold(_ point: CGPoint, on reader: ReaderController) {
        let hold = SelectionHold()
        hold.point = point
        hold.phase = .began
        reader.selection.held(hold)
        hold.phase = .ended
        reader.selection.held(hold)
    }

    private func selectionMenu(in reader: ReaderController) throws -> SelectionMenu {
        try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionMenu }.first)
    }

    private func deleteButton(in reader: ReaderController) throws -> UIButton? {
        let menu = try selectionMenu(in: reader)
        guard !menu.isHidden, menu.isUserInteractionEnabled else { return nil }
        return menu.subviews.compactMap { $0 as? UIButton }.first {
            !$0.isHidden && $0.isEnabled && $0.accessibilityIdentifier == "selection.delete"
        }
    }

    func testPencilTapRevealsExistingCardWithoutStartingChat() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let point = try tip("window moves", in: reader, offset: 3)
        pencilTap(point, on: reader)
        let original = try XCTUnwrap(session.chapterItems.first)
        XCTAssertFalse(session.showsSidebar)
        XCTAssertNil(try deleteButton(in: reader))
        pencilTap(point, on: reader)
        XCTAssertTrue(session.showsSidebar)
        XCTAssertNil(session.activeCardID)
        XCTAssertEqual(session.chapterItems, [original])
        XCTAssertNil(try deleteButton(in: reader))
        await session.flush()
    }

    func testTappingAnotherHighlightReturnsToCardsAndKeepsDraft() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let other = try tip("moves along", in: reader, offset: 2)
        pencilTap(other, on: reader)
        let original = try XCTUnwrap(session.chapterItems.first)
        pencilTap(try tip("window moves", in: reader, offset: 3), on: reader)
        let chatID = try XCTUnwrap(session.chapterItems.first?.id)
        XCTAssertNotEqual(original.id, chatID)
        session.openExplanation(cardID: chatID)
        session.setDraft("保留草稿", cardID: chatID)
        pencilTap(other, on: reader)
        XCTAssertEqual(session.sidebar, .cards)
        XCTAssertEqual(session.record.cards[chatID]?.chat?.draft, "保留草稿")
        XCTAssertEqual(session.record.cards[original.id], original)
        await session.flush()
    }


    func testLongPressDeletesOnlyMarkedCardAndUndoRestoresDetails() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let target = try tip("tokens and pair", in: reader, offset: 3)
        pencilTap(try tip("tokens.", in: reader, offset: 3), on: reader)
        let neighbor = try XCTUnwrap(session.chapterItems.first)
        pencilTap(target, on: reader)
        let id = try XCTUnwrap(session.chapterItems.last?.id)
        XCTAssertNotEqual(id, neighbor.id)
        session.editCard(id, title: "同词第二处", note: "不能只取消高亮")
        session.record.cards.update(id) { $0.conversation.draft = "原来的草稿" }
        let original = try XCTUnwrap(session.record.cards[id])
        XCTAssertEqual(original.source.title, neighbor.source.title)
        fingerHold(target, on: reader)
        let delete = try XCTUnwrap(deleteButton(in: reader))
        XCTAssertEqual(delete.accessibilityLabel, "删除整卡")
        delete.sendActions(for: .touchUpInside)
        XCTAssertNil(session.record.cards[id])
        XCTAssertEqual(session.chapterItems, [neighbor])
        XCTAssertNil(reader.selection.temporary)
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[id], original)
        XCTAssertEqual(session.chapterItems.count, 2)
        await session.flush()
    }

    func testMenuDistinguishesPlainMarksNotesAndUnansweredChatsWhileVisible() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let point = try tip("window moves", in: reader, offset: 2)
        pencilTap(point, on: reader)
        let id = try XCTUnwrap(session.chapterItems.first?.id)
        fingerHold(point, on: reader)
        let menu = try selectionMenu(in: reader)
        let buttons = menu.subviews.compactMap { $0 as? UIButton }
        let mark = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "selection.mark" })
        let explain = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "selection.explain" })
        XCTAssertEqual(try deleteButton(in: reader)?.configuration?.title, "删除标记")
        XCTAssertEqual(mark.menu?.children.last?.title, "取消标记")
        XCTAssertEqual(explain.accessibilityLabel, "解释")
        session.record.cards.update(id) { $0.note = "备注" }
        reader.selection.refresh()
        XCTAssertEqual(try deleteButton(in: reader)?.configuration?.title, "删除整卡")
        XCTAssertEqual(mark.menu?.children.last?.title, "仅去掉高亮")
        XCTAssertEqual(explain.configuration?.title, "解释")
        session.record.cards.update(id) {
            $0.conversation.append(.assistant, text: LocalExplanation.missingExcerpt, quote: nil)
        }
        reader.selection.refresh()
        XCTAssertEqual(explain.configuration?.title, "继续对话")
        XCTAssertEqual(explain.accessibilityLabel, "继续对话")
        XCTAssertEqual(mark.accessibilityValue, "黄色")
        XCTAssertFalse(mark.menu?.children.contains { $0.title == "极光紫" } ?? true)
        session.record.cards.update(id) { $0.conversation.append(.assistant, text: "示例", quote: nil) }
        reader.selection.refresh()
        XCTAssertEqual(mark.accessibilityValue, "极光紫")
        XCTAssertEqual(explain.configuration?.title, "继续对话")
        await session.flush()
    }

    func testCompactMenuKeepsConversationAndDeleteWithinSeparateTapAreas() throws {
        var card = ReadingCard(id: UUID(), source: .text(CardSample.anchor()), highlight: .yellow)
        card.conversation.draft = "草稿"
        let menu = SelectionMenu(frame: .zero)
        for width: CGFloat in [132, 210, 288] {
            let frames = MenuFrames(frame: .init(x: 0, y: 0, width: width, height: 50), includesDelete: true)
            menu.display(frames, state: card.menuState, fallback: .yellow, sliding: false, deleteID: card.id)
            menu.layoutIfNeeded()
            for id in ["selection.explain", "selection.delete"] {
                let button = try XCTUnwrap(menu.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == id })
                button.layoutIfNeeded()
                let label = try XCTUnwrap(button.titleLabel)
                XCTAssertEqual(button.configuration?.title, id == "selection.delete" ? "删除整卡" : "继续对话")
                XCTAssertGreaterThanOrEqual(button.bounds.width, 44)
                XCTAssertTrue(menu.bounds.contains(button.frame))
                let size = label.sizeThatFits(CGSize(width: button.bounds.width, height: .greatestFiniteMagnitude))
                XCTAssertLessThanOrEqual(size.width, button.bounds.width + 1)
                XCTAssertLessThanOrEqual(size.height, button.bounds.height + 1)
                let point = CGPoint(x: button.frame.midX, y: button.frame.midY)
                XCTAssertEqual(frames.choice(at: point), id == "selection.delete" ? nil : .explain)
            }
        }
    }

    func testLongPressMenuSurvivesSidebarResizeAndStaleDeleteDoesNothing() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let target = try tip("window moves", in: reader, offset: 2)
        fingerHold(target, on: reader)
        XCTAssertNil(try deleteButton(in: reader))
        let saved = try XCTUnwrap(session.chapterItems.first)
        fingerHold(target, on: reader)
        reader.view.frame.size.width = 650
        reader.view.layoutIfNeeded()
        reader.selection.checkViewport()
        let menu = try selectionMenu(in: reader)
        XCTAssertTrue(session.showsSidebar)
        XCTAssertEqual(reader.selection.temporary?.key, saved.source.text?.key)
        let button = try XCTUnwrap(deleteButton(in: reader))
        menu.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(button.bounds.width, 44)
        XCTAssertTrue(reader.selection.visible.contains(menu.frame))
        reader.selection.cancel()
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(session.chapterItems, [saved])
        await session.flush()
    }

    func testPencilDwellOnExistingMarkRequiresSeparateTapToDelete() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let target = try tip("window moves", in: reader, offset: 3)
        pencilTap(target, on: reader)
        let original = try XCTUnwrap(reader.session.chapterItems.first)
        let token = UUID()
        reader.selection.sample(.began(token, target, 0, nil))
        reader.selection.advance(token, time: 350)
        XCTAssertNil(try deleteButton(in: reader))
        reader.selection.sample(.ended(token, target))
        let delete = try XCTUnwrap(deleteButton(in: reader))
        XCTAssertEqual(reader.session.chapterItems, [original])
        delete.sendActions(for: .touchUpInside)
        XCTAssertTrue(reader.session.chapterItems.isEmpty)
        await reader.session.flush()
    }

    func testTapAndHoldOnMiddleOfSingleLetterMarkReachPDFBetweenHandles() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let target = try tip("A window moves", in: reader)
        pencilTap(target, on: reader)
        XCTAssertEqual(reader.session.chapterItems.first?.source.title, "A")
        let hit = try XCTUnwrap(reader.view.hitTest(target, with: nil))
        XCTAssertTrue(hit === reader.pdf || hit.isDescendant(of: reader.pdf))
        await reader.session.flush()
    }


    func testLocateCardKeepsIdentityAcrossSimilarQuotesAndClearsInvalidFocus() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let first = try tip("tokens.", in: reader, offset: 2)
        pencilTap(first, on: reader)
        let a = try XCTUnwrap(session.chapterItems.first)
        pencilTap(try tip("tokens and pair", in: reader, offset: 3), on: reader)
        let b = try XCTUnwrap(session.chapterItems.last)
        XCTAssertEqual(a.source.title, b.source.title)
        XCTAssertNotEqual(a.id, b.id)
        session.showsSidebar = true
        pencilTap(first, on: reader)
        XCTAssertEqual(session.focusedCardID, a.id)
        let request = try XCTUnwrap(session.cardReveal)
        pencilTap(first, on: reader)
        XCTAssertNotEqual(session.cardReveal, request)
        reader.locateCard(b.id, collapseSidebar: false)
        XCTAssertEqual(session.focusedCardID, b.id)
        XCTAssertNil(session.activeCardID)
        XCTAssertNil(reader.selection.temporary)
        XCTAssertNil(session.record.cards[b.id]?.chat)
        XCTAssertNil(session.cardReveal)
        session.deleteCard(b.id)
        XCTAssertNil(session.focusedCardID)
        session.undoRemoval()
        reader.locateCard(a.id, collapseSidebar: true)
        XCTAssertEqual(session.focusedCardID, a.id)
        XCTAssertFalse(session.showsSidebar)
        reader.go(toPage: 2)
        XCTAssertNil(session.focusedCardID)
        XCTAssertNil(session.cardReveal)
        await session.flush()
    }

    func testFocusOutlinesOnlySelectedRangeWithoutReplacingMarkColor() {
        let anchor = CardSample.anchor()
        var first = ReadingCard(id: UUID(), source: .text(anchor), highlight: .yellow)
        first.conversation.messages = [.init(role: .assistant, text: "示例说明")]
        let second = ReadingCard(id: UUID(), source: .text(CardSample.anchor(at: 56)), highlight: .green)
        let layer = HighlightLayer()
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 612, height: 792), rotation: 0)
        layer.show([first, second], on: anchor.page, geometry: geometry, activeID: nil, page: nil, focusedID: second.id)
        XCTAssertEqual(layer.marks.map(\.color), [.aurora, .green])
        XCTAssertEqual(layer.marks.map(\.focused), [false, true])
        XCTAssertEqual(layer.marks.map(\.sparkle), [true, false])
    }


    func testDraggingFromMarkedTextOrRevisitingOldMenuCannotDeleteNeighbor() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let a = try tip("window moves", in: reader, offset: 3)
        let b = try tip("moves along", in: reader, offset: 3)
        pencilTap(a, on: reader)
        pencilTap(b, on: reader)
        fingerHold(a, on: reader)
        let previous = try XCTUnwrap(deleteButton(in: reader))
        fingerHold(b, on: reader)
        XCTAssertNotNil(try deleteButton(in: reader))
        previous.sendActions(for: .touchUpInside)
        XCTAssertEqual(session.chapterItems.count, 2)
        let hold = SelectionHold()
        hold.point = a
        hold.phase = .began
        reader.selection.held(hold)
        hold.point = b
        hold.phase = .ended
        reader.selection.held(hold)
        XCTAssertEqual(reader.selection.temporary?.quote, "window moves")
        XCTAssertNil(try deleteButton(in: reader))
        XCTAssertEqual(session.chapterItems.count, 3)
        await session.flush()
    }


    func testFingerHoldReleasedOffPageNeverOffersDelete() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let point = try tip("window moves", in: reader, offset: 3)
        pencilTap(point, on: reader)
        let original = reader.session.chapterItems
        let gesture = SelectionHold()
        gesture.point = point
        gesture.phase = .began
        reader.selection.held(gesture)
        gesture.point = CGPoint(x: -40, y: -40)
        gesture.phase = .ended
        reader.selection.held(gesture)
        XCTAssertNil(try deleteButton(in: reader))
        XCTAssertEqual(reader.session.chapterItems, original)
        XCTAssertFalse(reader.session.showsSidebar)
        await reader.session.flush()
    }

    func testPreciseHitOutranksPaddingOnNeighborAndUsesFocusInsideOverlap() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let source = try XCTUnwrap(page.string) as NSString
        let offset = source.range(of: "window moves").location
        func mark(_ start: Int, _ count: Int) throws -> ReadingCard {
            let text = try XCTUnwrap(page.selection(for: NSRange(location: offset + start, length: count)))
            let anchor = try XCTUnwrap(selection.anchor(from: text, in: doc, bookID: XCTUnwrap(session.book?.id)))
            let id = try XCTUnwrap(session.apply(.mark(.green), to: anchor))
            return try XCTUnwrap(session.record.cards[id])
        }
        let a = try mark(0, 3)
        let b = try mark(3, 3)
        let edge = CGPoint(x: a.source.region.maxX - 1, y: a.source.region.midY)
        session.focus(on: b.id)
        fingerHold(reader.pdf.convert(edge, from: page), on: reader)
        XCTAssertEqual(session.focusedCardID, a.id)
        let full = try mark(0, 6)
        session.focus(on: full.id)
        fingerHold(try tip("window moves", in: reader, offset: 4), on: reader)
        XCTAssertEqual(session.focusedCardID, full.id)
        let button = try XCTUnwrap(deleteButton(in: reader))
        button.sendActions(for: .touchUpInside)
        XCTAssertNil(session.record.cards[full.id])
        XCTAssertEqual(session.record.cards[a.id], a)
        XCTAssertEqual(session.record.cards[b.id], b)
        await session.flush()
    }


    func testNeighborMarkReceivesTouchInsidePreviousHandleHitBox() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        pencilTap(try tip("window moves", in: reader, offset: 3), on: reader)
        pencilTap(try tip("moves along", in: reader, offset: 2), on: reader)
        let a = try XCTUnwrap(reader.session.chapterItems.first)
        let b = try XCTUnwrap(reader.session.chapterItems.last)
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let next = reader.pdf.convert(b.source.region, from: page)
        fingerHold(try tip("window moves", in: reader, offset: 3), on: reader)
        let handle = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionHandle }.first { !$0.isStart })
        let point = CGPoint(x: next.minX + 3, y: next.maxY - 6)
        XCTAssertEqual(reader.session.focusedCardID, a.id)
        XCTAssertTrue(handle.frame.contains(point))
        let hit = try XCTUnwrap(reader.view.hitTest(point, with: nil))
        XCTAssertTrue(hit === reader.pdf || hit.isDescendant(of: reader.pdf))
        let knob = try XCTUnwrap(reader.view.hitTest(handle.convert(handle.dot.center, to: reader.view), with: nil))
        XCTAssertTrue(knob === handle || knob.isDescendant(of: handle))
        await reader.session.flush()
    }

    func testRevealedCardReplacesStaleListAnchorImmediately() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let a = try tip("window moves", in: reader, offset: 2)
        pencilTap(a, on: reader)
        let id = try XCTUnwrap(session.chapterItems.first?.id)
        pencilTap(try tip("moves along", in: reader, offset: 3), on: reader)
        session.rememberList(top: try XCTUnwrap(session.chapterItems.last?.id), offset: 30)
        pencilTap(a, on: reader)
        XCTAssertEqual(session.record.listPosition, .init(top: id, offset: 0))
        await session.flush()
    }

    func testPencilExitingPageTowardMenuCannotArmDeletionOnReturn() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let point = try tip("window moves", in: reader, offset: 2)
        pencilTap(point, on: reader)
        let token = UUID(), selection = reader.selection
        selection.sample(.began(token, point, 0, nil))
        selection.advance(token, time: 350)
        let bounds = try XCTUnwrap(selection.proposedMenu?.frame)
        let far = CGPoint(x: point.x, y: bounds.midY < point.y ? -40 : selection.visible.maxY + 40)
        selection.sample(.moved(token, far, 400, nil))
        selection.sample(.ended(token, point, time: 450))
        XCTAssertNil(try deleteButton(in: reader))
        XCTAssertEqual(reader.session.chapterItems.count, 1)
        await reader.session.flush()
    }

    func testLeavingViewportTowardMenuThenReturningCannotCreateMark() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let point = try tip("window moves", in: reader, offset: 2)
        let token = UUID(), selection = reader.selection
        selection.sample(.began(token, point, 0, nil))
        selection.advance(token, time: 350)
        let menu = try XCTUnwrap(selection.proposedMenu?.frame)
        let far = CGPoint(x: point.x, y: menu.midY < point.y ? -40 : selection.visible.maxY + 40)
        // 合并的触点跳过了按钮，下一次采样已回到原词。
        selection.sample(.moved(token, far, 400, nil))
        selection.sample(.ended(token, point, time: 450))
        XCTAssertTrue(reader.session.record.cards.items.isEmpty)
        XCTAssertNil(reader.session.activeCardID)
        XCTAssertEqual(selection.temporary?.quote, "window")
        selection.perform(.mark(.green))
        XCTAssertEqual(reader.session.chapterItems.map(\.highlight), [.green])
        await reader.session.flush()
    }


    func testNarrowWindowsLeaveThreeButtonsAndTouchedLineUncovered() {
        for width in [320.0, 375.0, 820.0] {
            let size = CGSize(width: width, height: 780)
            for y in [130.0, 610.0] {
                let point = CGPoint(x: width - 30, y: y)
                let panel = CardPanelLayout(size: size, visible: true, markY: y / size.height)
                let visible = CGRect(origin: .zero, size: size).inset(by: panel.insets)
                XCTAssertTrue(visible.contains(point))
                let text = CGRect(x: point.x - 58, y: point.y - 10, width: 78, height: 20)
                let frames = MenuFrames.place(near: point, avoiding: text, inside: visible, includesDelete: true)
                XCTAssertTrue(frames.map { visible.contains($0.frame) && !$0.frame.intersects(text) } == true)
                XCTAssertGreaterThanOrEqual(frames?.frame.width ?? 0, 3 * 44)
            }
        }
    }


    func testVisibleTextBesideFloatingCardStillAcceptsSelection() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let size = CGSize(width: 820, height: 1030)
        reader.view.frame.size = size
        reader.view.layoutIfNeeded()
        let panel = CardPanelLayout(size: size, visible: true, markY: 0.8)
        reader.session.showsSidebar = true
        reader.sidebarInsets = panel.insets
        let point = try tip("window moves", in: reader, offset: 3)
        XCTAssertLessThan(point.x, size.width - panel.width)
        XCTAssertLessThan(point.y, panel.insets.top)
        pencilTap(point, on: reader)
        XCTAssertEqual(reader.session.chapterItems.first?.source.title, "window")
        XCTAssertTrue(reader.selection.visible.contains(try selectionMenu(in: reader).frame))
        await reader.session.flush()
    }


    func testRepeatedTapsAtBothTextCornersReachPDFWhileHandlesRemainDraggable() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let point = try tip("window moves", in: reader, offset: 3)
        pencilTap(point, on: reader)
        fingerHold(point, on: reader)
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let line = reader.pdf.convert(try XCTUnwrap(reader.selection.temporary?.region), from: page)
        for p in [CGPoint(x: line.minX + 0.75, y: line.minY + 0.75),
                  CGPoint(x: line.maxX - 0.75, y: line.maxY - 0.75)] {
            let hit = try XCTUnwrap(reader.view.hitTest(p, with: nil))
            XCTAssertTrue(hit === reader.pdf || hit.isDescendant(of: reader.pdf))
        }
        let handles = reader.view.subviews.compactMap { $0 as? SelectionHandle }
        XCTAssertEqual(handles.count, 2)
        for handle in handles {
            for control in [handle.bar, handle.dot] {
                let p = handle.convert(control.center, to: reader.view)
                let hit = try XCTUnwrap(reader.view.hitTest(p, with: nil))
                XCTAssertTrue(hit === handle || hit.isDescendant(of: handle))
            }
        }
        await reader.session.flush()
    }

    // MARK: - 选文、精调与滑选


    func testDraggingFromMiddleKeepsBothWordsAndUsesLiftLocation() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let selection = reader.selection, id = UUID()
        let start = try tip("window moves", in: reader, offset: 3)
        let next = try tip("moves along", in: reader, offset: 2)
        let lift = try tip("along a", in: reader, offset: 2)
        selection.sample(.began(id, start, 0, nil))
        XCTAssertEqual(selection.temporary?.quote, "window")
        selection.sample(.moved(id, next, 40, nil))
        XCTAssertEqual(selection.temporary?.quote, "window moves")
        XCTAssertTrue(reader.session.record.cards.items.isEmpty)
        selection.sample(.ended(id, lift))
        let mark = try XCTUnwrap(reader.session.record.cards.items.first)
        XCTAssertEqual(mark.source.text?.quote, "window moves along")
        XCTAssertEqual(mark.highlight, .yellow)
        XCTAssertTrue(try XCTUnwrap(mark.source.text).matches(XCTUnwrap(reader.pdf.document?.page(at: 0))))
        await reader.session.flush()
    }

    func testWholeWordDragReversesAndCrossesLinesWithoutLosingFirstWord() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let selection = reader.selection, id = UUID()
        let start = try tip("sequence of", in: reader, offset: 3)
        let left = try tip("moves along", in: reader, offset: 2)
        let nextLine = try tip("creates a", in: reader, offset: 3)
        selection.sample(.began(id, start, 0, nil))
        selection.sample(.moved(id, left, 30, nil))
        XCTAssertEqual(selection.temporary?.quote, "moves along a sequence")
        selection.sample(.moved(id, start, 60, nil))
        XCTAssertEqual(selection.temporary?.quote, "sequence")
        selection.sample(.moved(id, nextLine, 90, nil))
        let text = try XCTUnwrap(selection.temporary)
        XCTAssertEqual(text.quote.split(whereSeparator: \.isNewline).joined(separator: " "),
                       "sequence of tokens. Each move creates")
        XCTAssertEqual(text.rects.count, 2)
        selection.sample(.cancelled)
        XCTAssertTrue(reader.session.record.cards.items.isEmpty)
        await reader.session.flush()
    }

    func testLiftWithoutMoveAndSlideToMenuKeepTheIntendedWords() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let selection = reader.selection
        let left = try tip("window moves", in: reader, offset: 3)
        let right = try tip("moves along", in: reader, offset: 2)
        let first = UUID()
        selection.sample(.began(first, right, 0, nil))
        selection.sample(.ended(first, left))
        let mark = try XCTUnwrap(reader.session.record.cards.items.first)
        XCTAssertEqual(mark.source.text?.quote, "window moves")

        let second = UUID()
        selection.sample(.began(second, left, 200, nil))
        selection.sample(.moved(second, right, 250, nil))
        selection.advance(second, time: 610)
        let menu = try XCTUnwrap(selection.proposedMenu?.frame)
        let explain = CGPoint(x: menu.maxX - 25, y: menu.midY)
        selection.sample(.moved(second, explain, 640, nil))
        selection.sample(.ended(second, explain))
        XCTAssertEqual(reader.session.activeCardID, mark.id)
        XCTAssertEqual(reader.session.record.cards.items.map(\.id), [mark.id])
        XCTAssertEqual(reader.session.record.cards[mark.id]?.source, mark.source)
        await reader.session.flush()
    }

    func testDwellThenLiftAlongLineIncludesLastWord() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let selection = reader.selection, id = UUID()
        let start = try tip("window moves", in: reader, offset: 3)
        let end = try tip("moves along", in: reader, offset: 2)
        selection.sample(.began(id, start, 0, nil))
        selection.advance(id, time: 350)
        let menu = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionMenu }.first)
        XCTAssertFalse(menu.isHidden)
        XCTAssertFalse(menu.frame.contains(end))
        selection.sample(.ended(id, end))
        XCTAssertEqual(reader.session.record.cards.items.first?.source.text?.quote, "window moves")
        await reader.session.flush()
    }

    func testFingerJitterOnOldMarkPreservesExactRangeUntilDrag() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let selection = reader.selection, id = UUID()
        let start = try tip("window moves", in: reader, offset: 3)
        let end = try tip("moves along", in: reader, offset: 2)
        selection.sample(.began(id, start, 0, nil))
        selection.sample(.moved(id, end, 40, nil))
        selection.sample(.ended(id, end))
        let old = try XCTUnwrap(reader.session.record.cards.items.first)
        reader.session.changeHighlight(.green, on: old.id)
        let hold = SelectionHold()
        hold.point = start
        hold.phase = .began
        selection.held(hold)
        hold.point.x += 1
        hold.phase = .changed
        selection.held(hold)
        XCTAssertEqual(selection.temporary?.key, old.source.text?.key)
        hold.phase = .ended
        selection.held(hold)
        XCTAssertEqual(reader.session.record.cards.items.map(\.id), [old.id])
        XCTAssertEqual(reader.session.record.cards[old.id]?.highlight, .green)
        await reader.session.flush()
    }

    func testHandleCanEndExactlyAtPreviousPencilTipWithoutIntermediateMove() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let selection = reader.selection, id = UUID()
        let start = try tip("window moves", in: reader, offset: 3)
        selection.sample(.began(id, start, 0, nil))
        selection.sample(.ended(id, start))
        let end = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionHandle }.first { !$0.isStart })
        let pan = SelectionPan()
        pan.phase = .began
        pan.point = end.center
        end.onPan?(pan)
        pan.phase = .ended
        pan.point = start
        end.onPan?(pan)
        let quote = try XCTUnwrap(reader.session.record.cards.items.first?.source.text?.quote)
        XCTAssertTrue("window".hasPrefix(quote) && quote.count < "window".count, quote)
        XCTAssertEqual(reader.session.record.cards.items.count, 1)
        await reader.session.flush()
    }

    func testWordSelectionHandlesRefineCharactersAndReopenSameCard() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let selection = reader.selection, id = UUID()
        let word = try tip("window moves", in: reader, offset: 3)
        selection.sample(.began(id, word, 0, nil))
        selection.sample(.ended(id, word))
        let card = try XCTUnwrap(reader.session.record.cards.items.first)
        reader.session.changeHighlight(.green, on: card.id)
        func dragHandle(start: Bool, to point: CGPoint) throws {
            let handle = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionHandle }.first { $0.isStart == start })
            let pan = SelectionPan()
            pan.point = point
            for phase in [UIGestureRecognizer.State.began, .changed, .ended] {
                pan.phase = phase
                handle.onPan?(pan)
            }
        }
        try dragHandle(start: false, to: tip("moves along", in: reader, offset: 2))
        let extended = try XCTUnwrap(selection.temporary?.quote)
        XCTAssertTrue(extended.hasPrefix("window m") && extended.count < "window moves".count, extended)
        try dragHandle(start: true, to: word)
        let refined = try XCTUnwrap(selection.temporary)
        XCTAssertFalse(refined.quote.hasPrefix("window"))
        XCTAssertTrue(extended.hasSuffix(refined.quote))
        let reopen = UUID()
        let middle = try tip("window moves", in: reader, offset: 5)
        selection.sample(.began(reopen, middle, 100, nil))
        selection.sample(.ended(reopen, middle))
        XCTAssertEqual(selection.temporary?.key, refined.key)
        XCTAssertEqual(reader.session.record.cards.items.map(\.id), [card.id])
        XCTAssertEqual(reader.session.record.cards[card.id]?.highlight, .green)
        await reader.session.flush()
    }

    func testAdjustFromSidebarSelectsExactSavedRangeWithoutMarkingAgain() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let doc = try XCTUnwrap(reader.pdf.document)
        let match = try XCTUnwrap(doc.findString("window moves", withOptions: []).first)
        let anchor = try XCTUnwrap(reader.selection.anchor(from: match, in: doc, bookID: XCTUnwrap(session.book?.id)))
        let id = try XCTUnwrap(session.apply(.mark(.green), to: anchor))
        let subset = try XCTUnwrap(doc.findString("moves", withOptions: []).first)
        let second = try XCTUnwrap(reader.selection.anchor(from: subset, in: doc, bookID: XCTUnwrap(session.book?.id)))
        session.apply(.mark(.pink), to: second)
        session.showsSidebar = true
        session.tools.choose(.pencil)
        reader.refreshTools()
        reader.go(toPage: 2)
        reader.adjustSelection(for: id, collapseSidebar: true)
        for _ in 0..<50 where reader.selection.temporary == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(reader.selection.temporary, anchor)
        XCTAssertEqual(session.tools.mode, .select)
        XCTAssertFalse(session.showsSidebar)
        XCTAssertEqual(session.record.cards.items.count, 2)
        XCTAssertEqual(session.record.cards[id]?.displayHighlight, .green)
        let menu = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionMenu }.first)
        XCTAssertFalse(menu.isHidden)
        session.deleteCard(id)
        XCTAssertNil(reader.selection.temporary)
        XCTAssertTrue(menu.isHidden)
        XCTAssertEqual(session.record.cards.items.count, 1)
        await session.flush()
    }

    func testAdjustUnmarkedCardLeavesManagementAndUndoAvailable() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session
        let doc = try XCTUnwrap(reader.pdf.document)
        let match = try XCTUnwrap(doc.findString("window moves", withOptions: []).first)
        let anchor = try XCTUnwrap(reader.selection.anchor(from: match, in: doc, bookID: XCTUnwrap(session.book?.id)))
        let id = try XCTUnwrap(session.apply(.mark(.green), to: anchor))
        session.editCard(id, title: "", note: "仍有备注")
        session.removeHighlight(id)
        reader.adjustSelection(for: id, collapseSidebar: false)
        let handle = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionHandle }.first { !$0.isStart })
        let pan = SelectionPan()
        pan.point = try tip("moves along", in: reader, offset: 1)
        for phase in [UIGestureRecognizer.State.began, .changed, .ended] {
            pan.phase = phase
            handle.onPan?(pan)
        }
        XCTAssertNotEqual(session.record.cards[id]?.source.text?.key, anchor.key)
        XCTAssertNil(session.record.cards[id]?.displayHighlight)
        XCTAssertTrue(session.canManageCards)
        let edited = session.record.cards[id]?.source
        pan.point = CGPoint(x: -60, y: -60)
        for phase in [UIGestureRecognizer.State.began, .changed, .ended] {
            pan.phase = phase
            handle.onPan?(pan)
        }
        XCTAssertTrue(session.canManageCards)
        XCTAssertEqual(session.record.cards[id]?.source, edited)
        session.undoRemoval()
        XCTAssertEqual(session.record.cards[id]?.displayHighlight, .green)
        XCTAssertEqual(session.record.cards[id]?.source, edited)
        await session.flush()
    }

    func testHandleOnReopenedMarkEditsExistingConversationInsteadOfDuplicatingIt() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let start = try tip("window moves", in: reader, offset: 3)
        let first = UUID()
        selection.sample(.began(first, start, 0, nil))
        selection.sample(.ended(first, start))
        let card = try XCTUnwrap(session.record.cards.items.first)
        session.changeHighlight(.green, on: card.id)
        session.record.cards.update(card.id) {
            $0.conversation.messages = [.init(role: .assistant, text: "示例说明")]
            $0.conversation.draft = "再看这句"
        }
        selection.cancel()
        XCTAssertTrue(selection.beginSelection(at: start, existingOnly: true))
        let handle = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionHandle }.first { !$0.isStart })
        let pan = SelectionPan()
        pan.point = try tip("moves along", in: reader, offset: 2)
        for phase in [UIGestureRecognizer.State.began, .changed, .ended] {
            pan.phase = phase
            handle.onPan?(pan)
        }
        XCTAssertEqual(session.record.cards.items.map(\.id), [card.id])
        let edited = try XCTUnwrap(session.record.cards[card.id])
        XCTAssertTrue(edited.source.title.hasPrefix("window m"))
        XCTAssertEqual(edited.source.text, selection.temporary)
        XCTAssertEqual(edited.displayHighlight, .green)
        XCTAssertEqual(edited.conversation.draft, "再看这句")
        XCTAssertEqual(edited.conversation.messages.first?.text, "示例说明")
        await session.flush()
    }

    func testPencilLiftHighlightsOnceWithoutInterruptingReading() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let word = try XCTUnwrap(doc.findString("window", withOptions: []).last(where: { $0.pages.first === page }))
        let rect = reader.pdf.convert(word.bounds(for: page), from: page)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let id = UUID()
        selection.sample(.began(id, point, 0, nil))
        selection.advance(id, time: 350)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        selection.sample(.ended(id, point))
        selection.sample(.ended(id, point))
        let mark = try XCTUnwrap(session.record.cards.items.first)
        XCTAssertEqual(mark.highlight, .yellow)
        XCTAssertEqual(mark.source.text?.quote, "window")
        XCTAssertNil(mark.chat)
        XCTAssertEqual(selection.temporary?.key, mark.source.text?.key)
        XCTAssertFalse(session.showsSidebar)
        selection.cancel()
        await session.flush()
        let restored = ReaderSession(root: root.appending(path: "Books"))
        await restored.restore()
        XCTAssertEqual(restored.record.cards.items, [mark])
        XCTAssertFalse(restored.showsSidebar)
    }

    func testSelectionInterruptionsAndRepeatedColorChoices() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        func point(_ text: String) throws -> CGPoint {
            let match = try XCTUnwrap(doc.findString(text, withOptions: []).first)
            let rect = reader.pdf.convert(match.bounds(for: page), from: page)
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        let start = try point("window")
        let other = try point("tokens")
        let interrupted = UUID()
        selection.sample(.began(interrupted, start, 0, nil))
        selection.sample(.cancelled)
        selection.sample(.ended(interrupted, start))
        let outside = CGPoint(x: -100, y: -100)
        let skippedMove = UUID()
        selection.sample(.began(skippedMove, start, 0, nil))
        selection.sample(.ended(skippedMove, outside))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        let crossed = UUID()
        selection.sample(.began(crossed, start, 100, nil))
        selection.sample(.moved(crossed, outside, 160, nil))
        selection.sample(.ended(crossed, outside))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.activeCardID)

        func select(_ point: CGPoint) {
            let token = UUID()
            selection.sample(.began(token, point, 200, nil))
            selection.sample(.ended(token, point))
        }
        select(start)
        let first = try XCTUnwrap(session.record.cards.items.first?.id)
        session.changeHighlight(.pink, on: first)
        select(other)
        XCTAssertFalse(session.showsSidebar)
        select(start)
        XCTAssertEqual(session.record.cards[first]?.displayHighlight, .pink)
        XCTAssertEqual(session.record.cards.items.filter { $0.id != first }.map(\.highlight), [.yellow])
        XCTAssertTrue(session.showsSidebar)
        XCTAssertEqual(session.focusedCardID, first)
        await session.flush()
    }

    func testExtendingFreshMarkOffPageRestoresOriginalBeforeExplaining() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let line = try XCTUnwrap(doc.findString("A window moves along a sequence of tokens.", withOptions: []).first)
        let rect = reader.pdf.convert(line.bounds(for: page), from: page)
        let origin = CGPoint(x: rect.minX + 3, y: rect.midY)
        let selection = reader.selection, token = UUID()
        selection.sample(.began(token, origin, 0, nil))
        selection.sample(.ended(token, origin))
        let original = try XCTUnwrap(reader.session.record.cards.items.first)
        let handle = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? SelectionHandle }.first { !$0.isStart })
        let pan = SelectionPan()
        pan.phase = .began
        handle.onPan?(pan)
        pan.phase = .changed
        pan.point = CGPoint(x: rect.maxX - 3, y: rect.midY)
        handle.onPan?(pan)
        XCTAssertNotEqual(selection.temporary?.key, original.source.text?.key)
        pan.point = CGPoint(x: reader.pdf.bounds.maxX + 30, y: rect.midY)
        handle.onPan?(pan)
        pan.phase = .ended
        handle.onPan?(pan)
        selection.perform(.explain)
        XCTAssertEqual(reader.session.activeCardID, original.id)
        XCTAssertEqual(reader.session.record.cards.items.map(\.id), [original.id])
        XCTAssertEqual(reader.session.record.cards[original.id]?.source, original.source)
        await reader.session.flush()
    }

    func testMultiLineExplanationShowsOneStarAndRespectsReaderColor() {
        var anchor = CardSample.anchor()
        anchor.rects.append(CGRect(x: 72, y: 421, width: 198, height: 20))
        var card = ReadingCard(id: UUID(), source: .text(anchor), highlight: .yellow)
        card.conversation.messages = [.init(role: .assistant, text: "先从输入开始看。")]
        let layer = HighlightLayer()
        let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 612, height: 792), rotation: 0)
        layer.show([card], on: anchor.page, geometry: geometry, activeID: nil, page: nil)
        XCTAssertEqual(layer.marks.map(\.color), [.aurora, .aurora])
        XCTAssertEqual(layer.marks.map(\.sparkle), [true, false])
        card.highlight = .green
        layer.show([card], on: anchor.page, geometry: geometry, activeID: nil, page: nil)
        XCTAssertEqual(layer.marks.map(\.color), [.green, .green])
        XCTAssertEqual(layer.marks.map(\.sparkle), [true, false])
        var cards = ChapterCards()
        cards.insert(card)
        cards.removeHighlight(card.id)
        layer.show(cards.items, on: anchor.page, geometry: geometry, activeID: card.id, page: nil)
        XCTAssertTrue(layer.marks.isEmpty)
    }

    func testReaderModesAndSelectionCommit() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session, selection = reader.selection
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let line = try XCTUnwrap(doc.findString("window", withOptions: []).last(where: { $0.pages.first === page }))
        let rect = reader.pdf.convert(line.bounds(for: page), from: page)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        XCTAssertTrue(selection.beginSelection(at: point))
        session.tools.choose(.pencil)
        reader.refreshTools()
        selection.perform(.mark(.yellow))
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertFalse(selection.beginSelection(at: point))
        session.tools.choose(.select)
        reader.refreshTools()
        XCTAssertTrue(selection.beginSelection(at: point))
        selection.perform(.mark(.green))
        let marked = try XCTUnwrap(session.record.cards.items.first)
        XCTAssertEqual(marked.source.text?.quote,"window")
        XCTAssertFalse(session.showsSidebar)
        XCTAssertNil(session.activeCardID)
        XCTAssertTrue(selection.beginSelection(at: point))
        selection.perform(.explain)
        XCTAssertEqual(marked.id, session.activeCardID)
        XCTAssertEqual(session.record.cards.items.count,1)
        XCTAssertEqual(session.tools.activity, .idle)
        await session.flush()
        let restored = ReaderSession(root: root.appending(path: "Books"))
        await restored.restore()
        XCTAssertEqual(restored.record.cards.items.map(\.id), [marked.id])
        XCTAssertEqual(restored.record.cards.items.first?.highlight,.green)
        reader.go(toPage: 2)
        XCTAssertTrue(session.chapterItems.isEmpty)
    }

    func testMenuUsesNearbyWhitespaceInsteadOfObscuringHeading() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        reader.view.frame.size.width = 767
        reader.view.setNeedsLayout()
        reader.view.layoutIfNeeded()
        let doc = try XCTUnwrap(reader.pdf.document)
        let page = try XCTUnwrap(doc.page(at: 0))
        let heading = try XCTUnwrap(doc.findString("A sliding window", withOptions: []).first)
        let line = try XCTUnwrap(doc.findString("A window moves along a sequence of tokens.", withOptions: []).first)
        let titleRect = reader.pdf.convert(heading.bounds(for: page), from: page)
        let rect = reader.pdf.convert(line.bounds(for: page), from: page)
        let tip = CGPoint(x: rect.maxX - 2, y: rect.midY)
        XCTAssertTrue(reader.selection.beginSelection(at: tip))
        let menu = try XCTUnwrap(reader.selection.proposedMenu)
        XCTAssertFalse(menu.frame.intersects(titleRect.insetBy(dx: -4, dy: -4)), "\(menu.frame) \(titleRect)")
        XCTAssertFalse(menu.frame.intersects(rect))
        XCTAssertTrue(reader.selection.visible.contains(menu.frame))
    }

    func testMenuAvoidsOnlyOverlappingSidebar() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        reader.view.frame.size.width = 750
        reader.view.layoutIfNeeded()
        reader.session.showsSidebar = true
        reader.sidebarInsets = .zero
        XCTAssertEqual(reader.selection.visible.width, 750, accuracy: 1)
        reader.sidebarInsets.right = 320
        XCTAssertEqual(reader.selection.visible.width, 430, accuracy: 1)
    }

    func testCancelHasNoEffects() {
        let session = ReaderSession()
        let selection = SelectionController()
        selection.temporary = CardSample.anchor()
        selection.cancel()
        XCTAssertNil(selection.temporary)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.activeCardID)
    }

    func testBrokenIdentifierKeepsLineRects() throws {
        let fragments = [CGRect(x:10,y:42,width:32,height:12),CGRect(x:45,y:42,width:49,height:12)]
        let anchor = try XCTUnwrap(TextAnchor.make(page:.init(bookID:"book",index:1),
                                                   ranges:[.init(location:0,length:5),.init(location:6,length:5)],
                                                   rects:fragments,quote:"input\nchunk",source:"input\nchunk"))
        XCTAssertEqual(anchor.quote, "input\nchunk")
        XCTAssertTrue(anchor.needsReview)
        XCTAssertEqual(anchor.rects,fragments)
    }

    func testCrossPageAndMissingText() throws {
        let document = try XCTUnwrap(PDFDocument(data:SamplePDF.make()))
        let page = try XCTUnwrap(document.page(at:0))
        let text = try XCTUnwrap(page.string) as NSString
        let range = text.range(of:"stride")
        let selected = try XCTUnwrap(page.selection(for:range))
        let controller = SelectionController()
        controller.temporary = try XCTUnwrap(controller.anchor(from:selected,in:document,bookID:"test"))
        XCTAssertFalse(controller.mayExtend(to:.init(bookID:"test",index:1)))
        XCTAssertEqual(controller.temporary?.quote,"stride")
        XCTAssertNil(controller.anchor(from: PDFSelection(document:document),in:document,bookID:"test"))
        let secondPage = try XCTUnwrap(document.page(at:1))
        selected.add(try XCTUnwrap(secondPage.selection(for:range)))
        XCTAssertNil(controller.anchor(from:selected, in:document, bookID:"test"))
    }

    func testAnchorRoundTripOnRotatedCrop() throws {
        let doc = try XCTUnwrap(PDFDocument(data:SamplePDF.make()))
        let page = try XCTUnwrap(doc.page(at:0))
        page.setBounds(CGRect(x:12,y:28,width:579,height:740),for:.cropBox)
        page.rotation = 90
        let matches = doc.findString("stride",withOptions:[])
        let controller = SelectionController()
        let first = try XCTUnwrap(controller.anchor(from:matches[0],in:doc,bookID:"A"))
        let second = try XCTUnwrap(controller.anchor(from:matches[1],in:doc,bookID:"A"))
        XCTAssertNotEqual(first.key,second.key)
        XCTAssertNotEqual(first.rects,second.rects)
        XCTAssertTrue(first.matches(page))
        var broken = first
        broken.quote = "not this passage"
        XCTAssertFalse(broken.matches(page))
        XCTAssertEqual(first.rects,broken.rects)
    }
}
