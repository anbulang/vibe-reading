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
    private var origin = CGRect.null
    private var crossed = false
    private var adjustment: (anchor: TextAnchor, tip: CGPoint)?
    private var freshMarkID: UUID?

    private var canSelect: Bool {
        guard let reader else { return false }
        let s = reader.session
        return s.tools.mode == .select && !s.readOnly && !s.busy && reader.bookID == s.book?.id
            && (s.tools.activity == .idle || s.tools.activity == .selecting)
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
        menu.changeColor = { [weak self] in self?.changeColor($0) }
        start.onPan = { [weak self] in self?.adjust($0, first: true) }
        end.onPan = { [weak self] in self?.adjust($0, first: false) }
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
        freshMarkID = nil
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

    @discardableResult
    func beginSelection(at point: CGPoint, existingOnly: Bool = false) -> Bool {
        cancel()
        guard canSelect, let reader, let id = reader.bookID, let doc = reader.pdf.document,
              let page = reader.pdf.page(for: point, nearest: false) else { return false }
        let pdf = reader.pdf
        let position = pdf.convert(point, to: page)
        let key = PageKey(bookID: id, index: doc.index(for: page))
        let existing = reader.session.record.cards.items.reversed().first { card in
            guard card.source.page == key, card.displayHighlight != nil, let text = card.source.text else { return false }
            return text.rects.contains { $0.insetBy(dx: -2, dy: -1).contains(position) }
        }
        if let selected = existing?.source.text {
            temporary = selected
        } else if !existingOnly, let selected = page.selectionForWord(at: position),
                  selected.bounds(for: page).insetBy(dx: -3, dy: -3).contains(position) {
            temporary = anchor(from: selected, in: doc, bookID: id)
        }
        guard let temporary else { return false }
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
        guard let reader, visible.contains(point), let doc = reader.pdf.document,
              let bookID = reader.bookID, let target = reader.pdf.page(for: point, nearest: false) else { return false }
        return mayExtend(to: .init(bookID: bookID, index: doc.index(for: target)))
    }

    private func extend(to point: CGPoint) {
        guard let reader, let doc = reader.pdf.document, let page, let bookID = reader.bookID else { return }
        let pdf = reader.pdf
        guard onStartingPage(point) else {
            if !crossed { reader.session.notice("请分两页标记") }
            crossed = true
            timer?.cancel()
            scheduledTime = nil
            menu.isHidden = true
            return
        }
        let position = pdf.convert(point, to: page)
        guard let selected = page.selection(from: fixed, to: position),
              let anchor = anchor(from: selected, in: doc, bookID: bookID) else { return }
        tip = point
        temporary = anchor
        menu.isHidden = true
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
        guard let reader else { return .zero }
        var rect = reader.pdf.bounds.inset(by: reader.pdf.safeAreaInsets)
        rect.size.width = max(0, rect.width - reader.sidebarOverlap)
        return rect
    }

    var proposedMenu: MenuFrames? {
        guard let page, let reader, let temporary else { return nil }
        let area = reader.pdf.convert(temporary.region, from: page)
        return .place(near: tip, avoiding: area, inside: visible) { candidate in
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
        let frames = proposedMenu ?? .tapOnly(in: visible, near: tip)
        let card = selectedCard
        let marked = card?.displayHighlight != nil
        if marked && !sliding {
            shade.marks = []
            reader.session.tools.activity = .idle
        }
        menu.display(frames, color: card?.displayHighlight ?? markingColor, marked: marked,
                     hasExplanation: card?.hasExplanation == true, sliding: sliding)
        if temporary.needsReview && !sliding { reader.session.notice("请核对原文") }
    }

    private func finishSelection(at point: CGPoint) {
        checkViewport()
        guard temporary != nil else { return }
        // 最后一段移动可能被系统合并。抬笔时再核对一次，越界拖柄回到原选段。
        guard !crossed, onStartingPage(point) else {
            if !crossed { reader?.session.notice("请分两页标记") }
            if let adjustment {
                temporary = adjustment.anchor
                tip = adjustment.tip
                draw()
            }
            showMenu()
            return
        }
        perform(.mark(markingColor))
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
                reader.overlays.updateTools()
            }
            showMenu()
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

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard token == nil, adjustment == nil else { return }
        if beginSelection(at: gesture.location(in: reader?.pdf), existingOnly: true) { showMenu() }
    }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        guard token == nil, adjustment == nil else { return }
        let point = gesture.location(in: reader?.pdf)
        switch gesture.state {
        case .began: beginSelection(at: point)
        case .changed: extend(to: point)
        case .ended: finishSelection(at: point)
        case .cancelled, .failed: cancel()
        default: break
        }
    }

    private func adjust(_ gesture: UIPanGestureRecognizer, first: Bool) {
        guard token == nil, let reader, page != nil, let temporary else { return }
        switch gesture.state {
        case .began:
            guard let rect = first ? temporary.rects.last : temporary.rects.first else { return }
            fixed = CGPoint(x: first ? rect.maxX - 0.2 : rect.minX + 0.2, y: rect.midY)
            adjustment = (temporary, tip)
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
            if crossed { extend(to: point); return }
            switch choice.reduce(.move(id, point, time, force)) {
            case .drag: extend(to: point)
            case .preview(let hovered): menu.preview(hovered)
            default: break
            }
            schedule(id)
        case let .ended(id, point):
            guard token == id else { return }
            checkViewport()
            guard token == id else { return }
            timer?.cancel()
            scheduledTime = nil
            token = nil
            let effect = choice.reduce(.end(id, point))
            if crossed { showMenu(); return }
            switch effect {
            case .commit(.explain): perform(.explain)
            case .commit(.mark): perform(.mark(markingColor))
            case .finishSelection: finishSelection(at: point)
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
