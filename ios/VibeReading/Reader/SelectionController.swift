import PDFKit

@MainActor
final class SelectionController: NSObject, UIGestureRecognizerDelegate {
    weak var reader: ReaderController?
    var temporary: TextAnchor?
    private let pencil = PencilSelectionGesture()
    private lazy var finger = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
    private let menu = SelectionMenu()
    private let shade = HighlightLayer()
    private let start = SelectionHandle(isStart: true)
    private let end = SelectionHandle(isStart: false)
    private var choice = PencilChoiceState()
    private var timer: Task<Void, Never>?
    private var scheduledTime: Int?
    private var token: UUID?
    private var tip = CGPoint.zero
    private var fixed = CGPoint.zero
    private var firstWord: NSRange?
    private var hasDragged = false
    private var origin = CGRect.null
    private var crossed = false
    private var adjustment: (anchor: TextAnchor, tip: CGPoint, savedCardID: UUID?)?
    private var freshMarkID: UUID?
    private var hitMarkID: UUID?
    private var heldMark = false

    private var deleteID: UUID? {
        guard heldMark, token == nil, !hasDragged, !crossed, adjustment == nil, let id = hitMarkID,
              let card = selectedCard, card.id == id, card.displayHighlight != nil else { return nil }
        return id
    }

    private var canSelect: Bool {
        guard let reader else { return false }
        let s = reader.session
        return s.tools.mode == .select && !s.readOnly && !s.busy && reader.bookID == s.book?.id
            && (s.tools.activity == .idle || s.tools.activity == .selecting ||
                (s.tools.activity == .editing && s.activeCardID != nil))
    }

    func attach(to reader: ReaderController) {
        self.reader = reader
        let direct = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        finger.allowedTouchTypes = direct
        finger.minimumPressDuration = 0.35
        tap.allowedTouchTypes = direct
        tap.cancelsTouchesInView = false
        for gesture in [pencil as UIGestureRecognizer, finger, tap] {
            gesture.delegate = self
            reader.pdf.addGestureRecognizer(gesture)
        }
        pencil.onSample = { [weak self] in self?.sample($0) }
        menu.perform = { [weak self] in self?.perform($0) }
        menu.removeMark = { [weak self] in self?.removeMark() }
        menu.deleteCard = { [weak self] in self?.deleteMarkedCard($0) }
        menu.changeColor = { [weak self] in self?.changeColor($0) }
        start.onPan = { [weak self] in self?.adjust($0, first: true) }
        end.onPan = { [weak self] in self?.adjust($0, first: false) }
        for handle in [start, end] {
            handle.touchesOtherMark = { [weak self] point in
                guard let self, let reader = self.reader, let page, let temporary else { return false }
                let position = reader.pdf.convert(point, to: page)
                return reader.session.record.cards.items.contains { card in
                    guard let text = card.source.text, text.page == temporary.page, text.key != temporary.key,
                          card.displayHighlight != nil else { return false }
                    return text.rects.contains { $0.contains(position) }
                }
            }
        }
        for layer in [shade as UIView, start, end, menu] { reader.view.addSubview(layer) }
    }

    func refresh() {
        let available = canSelect
        if !available && temporary != nil { cancel() }
        if available, !menu.isHidden, token == nil, let card = selectedCard,
           card.hasExplanation != menu.hasExplanation { showMenu() }
        for gesture in [pencil as UIGestureRecognizer, finger, tap] where gesture.isEnabled != available {
            gesture.isEnabled = available
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { canSelect }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        (gestureRecognizer === finger || gestureRecognizer === pencil) && other is UILongPressGestureRecognizer
    }

    func cancel() {
        timer?.cancel()
        scheduledTime = nil
        token = nil
        _ = choice.reduce(.cancel)
        temporary = nil
        firstWord = nil
        hasDragged = false
        freshMarkID = nil
        hitMarkID = nil
        heldMark = false
        shade.marks = []
        start.isHidden = true
        end.isHidden = true
        menu.isHidden = true
        crossed = false
        adjustment = nil
        if reader?.session.tools.activity == .selecting { reader?.session.tools.activity = .idle }
    }

    private var page: PDFPage? {
        guard let key = temporary?.page, key.bookID == reader?.bookID else { return nil }
        return reader?.pdf.document?.page(at: key.index)
    }

    func checkViewport() {
        guard temporary != nil else { return }
        guard canSelect, let reader, let page else { cancel(); return }
        let now = reader.pdf.convert(page.bounds(for: .cropBox), from: page)
        if abs(origin.minX - now.minX) > 0.5 || abs(origin.minY - now.minY) > 0.5
            || abs(origin.width - now.width) > 0.5 || abs(origin.height - now.height) > 0.5 { cancel() }
    }

    // 展开侧栏时 PDFKit 会重新排版。只延续已经停稳的原标记，拖选和新选文仍然取消。
    struct MarkMenu {
        let id: UUID
        let key: TextKey
        let held: Bool
    }
    var menuForLayout: MarkMenu? {
        guard let id = hitMarkID, !menu.isHidden, token == nil, adjustment == nil,
              let reader, reader.session.showsSidebar, reader.session.focusedCardID == id,
              let card = selectedCard, card.id == id, card.displayHighlight != nil,
              let key = card.source.text?.key else { return nil }
        return MarkMenu(id: id, key: key, held: heldMark)
    }

    func restoreMenu(_ saved: MarkMenu?) {
        guard let saved, let reader, let card = reader.session.record.cards[saved.id],
              let anchor = card.source.text, anchor.key == saved.key, card.displayHighlight != nil,
              reader.session.focusedCardID == card.id, reader.session.showsSidebar else { return }
        present(anchor, restoring: saved)
    }

    // 从侧栏按保存的精确范围定位。重叠的标记不能通过再次模拟轻点来区分。
    func present(_ anchor: TextAnchor, restoring saved: MarkMenu? = nil) {
        cancel()
        guard canSelect, let reader, reader.bookID == anchor.page.bookID,
              let page = reader.pdf.document?.page(at: anchor.page.index),
              let first = anchor.rects.first else { return }
        reader.pdf.clearSelection()
        temporary = anchor
        hitMarkID = saved?.id
        heldMark = saved?.held == true
        origin = reader.pdf.convert(page.bounds(for: .cropBox), from: page)
        tip = reader.pdf.convert(CGPoint(x: first.midX, y: first.midY), from: page)
        draw()
        showMenu()
    }

    @discardableResult
    func beginSelection(at point: CGPoint, existingOnly: Bool = false) -> Bool {
        cancel()
        guard canSelect, let reader, let id = reader.bookID, let doc = reader.pdf.document,
              let page = reader.pdf.page(for: point, nearest: false) else { return false }
        let pdf = reader.pdf
        let position = pdf.convert(point, to: page)
        let key = PageKey(bookID: id, index: doc.index(for: page))
        let hits = reader.session.record.cards.items.reversed().filter { card in
            guard card.source.page == key, card.displayHighlight != nil, let text = card.source.text else { return false }
            return text.rects.contains { $0.insetBy(dx: -2, dy: -1).contains(position) }
        }
        // 先比对真实区域，扩大后的热区不能抢走相邻文字。重叠处优先刚选中的卡。
        let precise = hits.filter { card in
            card.source.text?.rects.contains { $0.contains(position) } == true
        }
        let candidates = precise.isEmpty ? hits : precise
        let existing = candidates.first { $0.id == reader.session.focusedCardID } ?? candidates.first
        if reader.session.tools.activity == .editing {
            guard existing != nil else { return false }
            reader.view.window?.endEditing(true)
        }
        let word = existingOnly ? nil : wordSelection(at: position, on: page)
        temporary = existing?.source.text ?? word.flatMap { anchor(from: $0, in: doc, bookID: id) }
        guard let temporary else { return false }
        hitMarkID = existing?.id
        // 轻点旧标记仍打开原卡。只有拖选才从笔尖命中的词重新确定边界。
        firstWord = word.flatMap { singleRange(of: $0, on: page) }
        pdf.clearSelection()
        tip = point
        fixed = position
        origin = pdf.convert(page.bounds(for: .cropBox), from: page)
        reader.session.tools.activity = .selecting
        if temporary.needsReview || !temporary.matches(page) { reader.session.notice("请核对原文") }
        draw()
        return true
    }

    private func onStartingPage(_ point: CGPoint) -> Bool {
        guard let reader, availableArea(at: point).contains(point), let doc = reader.pdf.document,
              let bookID = reader.bookID, let target = reader.pdf.page(for: point, nearest: false) else { return false }
        return mayExtend(to: .init(bookID: bookID, index: doc.index(for: target)))
    }

    private func wordSelection(at point: CGPoint, on page: PDFPage) -> PDFSelection? {
        guard let word = page.selectionForWord(at: point),
              word.bounds(for: page).insetBy(dx: -3, dy: -3).contains(point) else { return nil }
        return word
    }

    private func singleRange(of selection: PDFSelection, on page: PDFPage) -> NSRange? {
        guard selection.numberOfTextRanges(on: page) == 1 else { return nil }
        let range = selection.range(at: 0, on: page)
        guard range.location != NSNotFound, range.length > 0,
              range.location <= page.numberOfCharacters - range.length else { return nil }
        return range
    }

    private func dragSelection(to position: CGPoint, on page: PDFPage) -> PDFSelection? {
        // 拖柄保留字符精度。普通拖选按原文顺序合并两个词，跨行或反向时不依赖屏幕方向。
        if adjustment == nil, let firstWord,
           let target = wordSelection(at: position, on: page) ?? page.selection(from: fixed, to: position),
           let last = singleRange(of: target, on: page),
           let selection = page.selection(for: NSUnionRange(firstWord, last)) {
            return selection
        }
        return page.selection(from: fixed, to: position)
    }

    private func extend(to point: CGPoint) {
        guard let reader, let doc = reader.pdf.document, let page, let bookID = reader.bookID else { return }
        let pdf = reader.pdf
        guard onStartingPage(point) else {
            hitMarkID = nil
            if !crossed { reader.session.notice("请分两页标记") }
            crossed = true
            timer?.cancel()
            scheduledTime = nil
            menu.isHidden = true
            return
        }
        // 长按旧标记时容许轻微抖动。启拖后可回到原点，拖柄始终允许逐字调整。
        guard adjustment != nil || hasDragged || PencilChoiceState.moved(from: tip, to: point) else { return }
        hitMarkID = nil
        let position = pdf.convert(point, to: page)
        guard let selected = dragSelection(to: position, on: page),
              let anchor = anchor(from: selected, in: doc, bookID: bookID) else { return }
        tip = point
        hasDragged = true
        menu.isHidden = true
        guard temporary?.key != anchor.key else { return }
        temporary = anchor
        draw()
    }

    private func draw() {
        guard let reader, let page, let temporary else { return }
        let rects = temporary.rects.map { reader.pdf.convert($0, from: page) }
        guard let first = rects.first, let last = rects.last else { return }
        shade.frame = reader.pdf.frame
        shade.marks = rects.map { HighlightLayer.Mark(rect: $0, color: .blue) }
        start.place(at: first)
        end.place(at: last)
    }

    var visible: CGRect {
        availableArea(at: tip, forMenu: true)
    }

    private func availableArea(at point: CGPoint, forMenu: Bool = false) -> CGRect {
        guard let reader else { return .zero }
        let bounds = reader.pdf.bounds
        let safe = bounds.inset(by: reader.pdf.safeAreaInsets)
        let insets = reader.sidebarInsets
        let free = safe.inset(by: insets)
        // 浮层只占右侧一角。左侧仍能选文，宽度不够放菜单时借用浮层上方或下方的整行。
        if insets.top > 0 || insets.bottom > 0, !free.contains(point) {
            let beside = safe.intersection(bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 0,
                right: CardPanelLayout.panelWidth(in: bounds.width))))
            if beside.contains(point), !forMenu || beside.width >= 304 { return beside }
        }
        return free
    }

    var proposedMenu: MenuFrames? {
        guard let page, let reader, let temporary else { return nil }
        let area = reader.pdf.convert(temporary.region, from: page)
        return .place(near: tip, avoiding: area, inside: visible, includesDelete: deleteID != nil) { candidate in
            let box = reader.pdf.convert(candidate.insetBy(dx: -4, dy: -4), to: page)
            return page.selection(for: box)?.string?.isEmpty == false
        }
    }

    private var selectedCard: ReadingCard? {
        guard let temporary else { return nil }
        return reader?.session.record.cards.items.first { $0.source.text?.key == temporary.key }
    }

    private var markingColor: HighlightColor {
        if let color = selectedCard?.highlight { return color }
        if let freshMarkID, let color = reader?.session.record.cards[freshMarkID]?.highlight { return color }
        return .yellow
    }

    private func showMenu(sliding: Bool = false) {
        guard let reader, let temporary, canSelect else { cancel(); return }
        let frames = proposedMenu ?? .tapOnly(in: visible, near: tip, includesDelete: deleteID != nil)
        let card = selectedCard
        let marked = card?.displayHighlight != nil
        if !sliding && (marked || adjustment?.savedCardID != nil) {
            if marked { shade.marks = [] }
            reader.session.tools.activity = .idle
        }
        menu.display(frames, color: card?.displayHighlight ?? markingColor, marked: marked,
                     hasExplanation: card?.hasExplanation == true, sliding: sliding, deleteID: deleteID)
        if temporary.needsReview && !sliding { reader.session.notice("请核对原文") }
    }

    private func finishSelection(at point: CGPoint, trackingMenu: Bool = false) {
        checkViewport()
        guard temporary != nil else { return }
        // 最后一段移动可能被系统合并。抬笔时再核对一次，越界拖柄回到原选段。
        guard !crossed, onStartingPage(point) else {
            hitMarkID = nil
            if !crossed { reader?.session.notice("请分两页标记") }
            if let adjustment {
                temporary = adjustment.anchor
                tip = adjustment.tip
                draw()
            }
            showMenu()
            return
        }
        // 拖柄可以恰好停在上次点词的笔尖位置。手指或笔滑向菜单时保留预览。
        if !trackingMenu, adjustment != nil || point != tip {
            extend(to: point)
        }
        if let adjustment, let id = adjustment.savedCardID, let anchor = temporary, let reader {
            if !reader.session.adjustHighlight(id, to: anchor) {
                temporary = adjustment.anchor
                tip = adjustment.tip
                draw()
            }
            showMenu()
            return
        }
        if !revealHitMark() { perform(.mark(markingColor)) }
    }

    @discardableResult
    private func revealHitMark() -> Bool {
        guard let reader, let id = hitMarkID, !hasDragged, !crossed,
              let card = selectedCard, card.id == id, card.displayHighlight != nil else { return false }
        showMenu()
        reader.session.focusMark(id, existing: true, markY: tip.y / max(1, reader.pdf.bounds.height))
        reader.overlays.updateTools()
        return true
    }

    func perform(_ action: CardAction) {
        checkViewport()
        guard let temporary, let reader, canSelect else { cancel(); return }
        switch action {
        case .mark(let color):
            let existing = selectedCard
            if existing?.highlight != color || (freshMarkID != nil && existing?.id != freshMarkID) {
                guard let id = reader.session.apply(action, to: temporary, refining: freshMarkID) else {
                    cancel()
                    return
                }
                if existing?.id != freshMarkID { freshMarkID = nil }
                if existing == nil { freshMarkID = id }
            }
            showMenu()
            if let id = selectedCard?.id { reader.session.focusMark(id, existing: false) }
            reader.overlays.updateTools()
        case .explain:
            cancel()
            reader.session.apply(.explain, to: temporary)
            reader.overlays.updateTools()
        }
    }

    private func changeColor(_ color: HighlightColor) {
        checkViewport()
        guard canSelect, let reader, let id = selectedCard?.id else { cancel(); return }
        reader.session.changeHighlight(color, on: id)
        reader.overlays.updateTools()
        showMenu()
    }

    private func removeMark() {
        checkViewport()
        guard canSelect, let reader, let id = selectedCard?.id else { cancel(); return }
        cancel()
        reader.session.removeHighlight(id)
        reader.overlays.updateTools()
    }

    private func deleteMarkedCard(_ id: UUID) {
        checkViewport()
        guard let reader, canSelect, !menu.isHidden, deleteID == id,
              reader.session.canManageCards else { return }
        reader.session.deleteCard(id)
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard token == nil, adjustment == nil else { return }
        if beginSelection(at: gesture.location(in: reader?.pdf), existingOnly: true) {
            revealHitMark()
        } else if let reader, reader.session.activeCardID == nil {
            reader.session.focus(on: nil)
            reader.overlays.updateTools()
        }
    }

    @objc func held(_ gesture: UILongPressGestureRecognizer) {
        guard token == nil, adjustment == nil else { return }
        let point = gesture.location(in: reader?.pdf)
        switch gesture.state {
        case .began: beginSelection(at: point)
        case .changed: extend(to: point)
        case .ended:
            heldMark = hitMarkID != nil
            finishSelection(at: point)
        case .cancelled, .failed: cancel()
        default: break
        }
    }

    private func adjust(_ gesture: UIPanGestureRecognizer, first: Bool) {
        guard token == nil, let reader, page != nil, let temporary else { return }
        switch gesture.state {
        case .began:
            guard let rect = first ? temporary.rects.last : temporary.rects.first else { return }
            hitMarkID = nil
            fixed = CGPoint(x: first ? rect.maxX - 0.2 : rect.minX + 0.2, y: rect.midY)
            // 只有明确拖动端点才修改旧卡。直接在旧高亮上另起一次拖选仍可创建新标记。
            let card = selectedCard
            let isFresh = card?.id == freshMarkID && card?.hasDetails == false
            adjustment = (temporary, tip, isFresh ? nil : card?.id)
            crossed = false
            reader.session.tools.activity = .selecting
            menu.isHidden = true
        case .changed: extend(to: gesture.location(in: reader.pdf))
        case .ended:
            finishSelection(at: gesture.location(in: reader.pdf))
            adjustment = nil
        case .cancelled, .failed: cancel()
        default: break
        }
    }

    func sample(_ sample: PencilSelectionGesture.Sample) {
        switch sample {
        case let .began(id, point, time, force):
            guard beginSelection(at: point) else { return }
            token = id
            _ = choice.reduce(.begin(id, point, time, force))
            schedule(id)
        case let .moved(id, point, time, force):
            guard token == id else { return }
            checkViewport()
            guard token == id, !crossed else { return }
            // 合并采样可能直接跳过菜单。越出可操作区域后即使又滑回原词，也只能手动确认。
            guard availableArea(at: point).contains(point) else { extend(to: point); return }
            switch choice.reduce(.move(id, point, time, force)) {
            case .drag: extend(to: point)
            case .preview(let hovered):
                // 按钮可能正好在页缝另一侧，只允许朝实际按钮所在的区域跨缝滑选。
                let path = menu.frame.union(CGRect(origin: tip, size: CGSize(width: 1, height: 1)))
                if hovered == nil && !path.contains(point) && !onStartingPage(point) {
                    extend(to: point)
                    return
                }
                menu.preview(hovered)
            default: break
            }
            schedule(id)
        case let .ended(id, point, time):
            guard token == id else { return }
            checkViewport()
            guard token == id else { return }
            timer?.cancel()
            scheduledTime = nil
            token = nil
            let trackingMenu = choice.tracksMenu(at: point)
            heldMark = hitMarkID != nil && choice.isLongPress(at: point, time: time)
            let effect = choice.reduce(.end(id, point))
            if crossed { showMenu(); return }
            switch effect {
            case .commit(.explain): perform(.explain)
            case .commit(.mark):
                if !revealHitMark() { perform(.mark(markingColor)) }
            case .finishSelection: finishSelection(at: point, trackingMenu: trackingMenu)
            case .keep: showMenu()
            default: cancel()
            }
        case .cancelled: cancel()
        }
    }

    func advance(_ id: UUID, time: Int) {
        checkViewport()
        if choice.reduce(.tick(id, time, proposedMenu)) == .show { showMenu(sliding: true) }
    }

    private func schedule(_ id: UUID) {
        guard token == id, !crossed, let deadline = choice.deadline, deadline != scheduledTime else { return }
        timer?.cancel()
        scheduledTime = deadline
        timer = Task { [weak self] in
            let delay = max(0, deadline - Int(ProcessInfo.processInfo.systemUptime * 1000))
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self, self.token == id else { return }
            self.advance(id, time: Int(ProcessInfo.processInfo.systemUptime * 1000))
        }
    }

    func mayExtend(to page: PageKey) -> Bool { temporary?.page == page }

    func anchor(from selection: PDFSelection, in document: PDFDocument, bookID: String) -> TextAnchor? {
        guard selection.pages.count == 1, let page = selection.pages.first, page.document === document,
              let quote = selection.string, let source = page.string as NSString? else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound else { return nil }
        var ranges = (0..<selection.numberOfTextRanges(on: page)).map { selection.range(at: $0, on: page) }
            .filter { $0.location != NSNotFound && $0.length > 0 }
        guard ranges.allSatisfy({ $0.location >= 0 && $0.location <= source.length - $0.length }) else { return nil }
        let rects = selection.selectionsByLine().map { $0.bounds(for: page) }
        var readback = ranges.map { source.substring(with: $0) }.joined()
        // PDFKit 点选行末单词时可能把换行计入范围，却不放进引文。只裁掉可证实的尾部换行。
        let extra = readback.utf16.count - quote.utf16.count
        if extra > 0, readback.hasPrefix(quote), readback.dropFirst(quote.count).allSatisfy(\.isNewline),
           let last = ranges.indices.last, ranges[last].length > extra {
            ranges[last].length -= extra
            readback = ranges.map { source.substring(with: $0) }.joined()
        }
        return TextAnchor.make(page: PageKey(bookID: bookID, index: index), ranges: ranges,
                               rects: rects, quote: quote, source: readback)
    }
}
