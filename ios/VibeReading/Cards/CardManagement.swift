import Foundation
import Observation

// 只保存在本书的当前会话中。整卡以外的操作只保留移除的部分，撤销不覆盖随后的编辑。
@MainActor @Observable
final class CardRemovalHistory {
    enum Item {
        case card(ReadingCard, redraw: UUID? = nil)
        case highlight(UUID, HighlightColor?, ReadingCard.HighlightPreference?)
        case attachment(UUID, InkAttachment, Int)

        var message: String {
            switch self {
            case .card: "已删除卡片"
            case .highlight: "已取消标记"
            case .attachment: "已移除手写附件"
            }
        }

        var cardID: UUID {
            switch self {
            case .card(let card, _): card.id
            case .highlight(let id, _, _), .attachment(let id, _, _): id
            }
        }
    }

    private var items: [Item] = []
    private var expires: ContinuousClock.Instant?
    @ObservationIgnored private var timer: Task<Void, Never>?

    var last: Item? {
        guard let expires, .now < expires else { return nil }
        return items.last
    }

    func push(_ item: Item) {
        if last == nil { items.removeAll() }
        items.append(item)
        renew()
    }

    func didUndo() {
        _ = items.popLast()
        renew()
    }

    // 只有删除后在原处新划的纯标记可吸收。移动到相同范围的旧卡有自己的身份。
    func trackRedraw(_ newID: UUID, for key: TextKey) {
        guard let index = items.lastIndex(where: {
            if case .card(let deleted, _) = $0 { return deleted.source.text?.key == key }
            return false
        }), case .card(let deleted, _) = items[index] else { return }
        items[index] = .card(deleted, redraw: newID)
    }

    func postponeConflict(on id: UUID) {
        // 暂时不能复原的卡和它的附件留在栈底，仍可在腾出选段后撤销。
        items = items.filter { $0.cardID == id } + items.filter { $0.cardID != id }
    }

    func forgetHighlight(on id: UUID) {
        items.removeAll {
            if case .highlight(let target, _, _) = $0 { return id == target }
            return false
        }
        if items.isEmpty { clear() }
    }

    func clear() {
        timer?.cancel()
        timer = nil
        expires = nil
        items.removeAll()
    }

    private func renew() {
        timer?.cancel()
        guard !items.isEmpty else { clear(); return }
        let end = ContinuousClock.now.advanced(by: .seconds(10))
        expires = end
        timer = Task { [weak self] in
            do { try await Task.sleep(until: end, clock: .continuous) } catch { return }
            if self?.expires == end { self?.clear() }
        }
    }
}

extension ReaderSession {
    var canManageCards: Bool {
        !readOnly && canNavigate && attachmentPreview == nil
            && (tools.activity == .idle || tools.activity == .editing)
    }

    func editableCard(_ id: UUID) -> ReadingCard? {
        guard canManageCards, let card = record.cards[id], card.source.page.bookID == book?.id else { return nil }
        return card
    }

    func editCard(_ id: UUID, title: String, note: String) {
        guard let card = editableCard(id) else { return }
        func cleaned(_ text: String) -> String? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let title = cleaned(title), note = cleaned(note)
        guard title != card.customTitle || note != card.note else { return }
        record.cards.update(id) {
            $0.customTitle = title
            $0.note = note
        }
        changed(immediate: true)
    }

    func adjustHighlight(_ id: UUID, to anchor: TextAnchor) -> Bool {
        guard !readOnly, canNavigate, tools.mode == .select, anchor.valid,
              tools.activity == .selecting || tools.activity == .idle,
              anchor.page.bookID == book?.id, let old = record.cards[id]?.source.text,
              anchor.page == old.page else { return false }
        guard old.key != anchor.key else { return true }
        guard !record.cards.items.contains(where: { $0.source.text?.key == anchor.key }) else {
            notice("这里已有另一张卡片，已保留原选段")
            return false
        }
        record.cards.update(id) {
            $0.chat?.rememberSource(old.quote)
            $0.source = .text(anchor)
        }
        record.cards.sort()
        controller?.overlays.updateTools()
        changed(immediate: true)
        return true
    }

    func changeHighlight(_ color: HighlightColor, on id: UUID) {
        guard let card = editableCard(id), card.source.text != nil,
              color != .aurora || card.hasExplanation else { return }
        removals.forgetHighlight(on: id)
        record.cards.update(id) {
            $0.highlight = color == .aurora ? .yellow : color
            $0.highlightPreference = color == .aurora ? nil : .manual
        }
        controller?.overlays.updateTools()
        changed(immediate: true)
    }

    func remark(_ id: UUID) {
        guard let card = editableCard(id), card.source.text != nil, card.displayHighlight == nil else { return }
        removals.forgetHighlight(on: id)
        record.cards.update(id) { $0.mark(.yellow) }
        finishCardChange()
    }

    func removeHighlight(_ id: UUID) {
        guard let card = editableCard(id), card.source.text != nil, card.displayHighlight != nil else { return }
        record.cards.removeHighlight(id)
        if record.cards[id] == nil {
            didDelete(card)
        } else {
            discardMarkTip(for: id)
            removals.push(.highlight(id, card.highlight, card.highlightPreference))
            finishCardChange()
        }
    }

    func deleteCard(_ id: UUID) {
        guard let card = editableCard(id) else { return }
        record.cards.remove(id)
        didDelete(card)
    }

    private func didDelete(_ card: ReadingCard) {
        conversationRequests.invalidate { $0.cardID == card.id && $0.bookID == card.source.page.bookID }
        if cloudConfirmation?.cardID == card.id { cloudConfirmation = nil }
        removals.push(.card(card))
        if activeCardID == card.id {
            activeCardID = nil
            if tools.activity == .editing { tools.activity = .idle }
        }
        clearMissingListPosition(card.id)
        finishCardChange()
    }

    func removeAttachment(_ attachmentID: UUID, from id: UUID) {
        guard let card = editableCard(id), card.canRemoveAttachment,
              let index = card.attachments.firstIndex(where: { $0.id == attachmentID }) else { return }
        removals.push(.attachment(id, card.attachments[index], index))
        record.cards.update(id) { $0.attachments.remove(at: index) }
        refreshInkSource(id)
        finishCardChange()
    }

    private func refreshInkSource(_ id: UUID) {
        guard let card = record.cards[id], case .ink = card.source, let first = card.attachments.first else { return }
        record.cards.update(id) { $0.source = .ink(first.page, first.region) }
        record.cards.sort()
    }

    func undoRemoval() {
        guard canManageCards, let item = removals.last else { return }
        switch item {
        case .card(var card, let redraw):
            guard card.source.page.bookID == book?.id, record.cards[card.id] == nil else { return }
            // 删除后马上重划同一段，保留新颜色。两张卡都有内容时绝不静默覆盖。
            if let key = card.source.text?.key,
               let current = record.cards.items.first(where: { $0.source.text?.key == key }) {
                guard current.id == redraw, !current.hasDetails else {
                    removals.postponeConflict(on: card.id)
                    notice("该选段已占用，调整另一张卡的范围后可撤销")
                    return
                }
                card.highlight = current.highlight
                card.highlightPreference = current.highlightPreference
                removals.forgetHighlight(on: card.id)
                record.cards.remove(current.id)
                clearMissingListPosition(current.id)
            }
            if card.conversation.pendingID != nil { card.conversation.interrupt() }
            record.cards.insert(card)
        case .highlight(let id, let color, let preference):
            guard let card = editableCard(id), card.displayHighlight == nil else { return }
            record.cards.update(id) {
                $0.highlight = color
                $0.highlightPreference = preference
            }
        case .attachment(let id, let copy, let index):
            guard let card = editableCard(id), !card.attachments.contains(where: { $0.id == copy.id }) else { return }
            record.cards.update(id) { $0.attachments.insert(copy, at: min(index, card.attachments.count)) }
            refreshInkSource(id)
        }
        removals.didUndo()
        finishCardChange()
    }

    private func finishCardChange() {
        controller?.selection.cancel()
        controller?.overlays.updateTools()
        changed(immediate: true)
    }
}
