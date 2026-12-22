import PencilKit

/// 以读者在按钮上实际看到的页码和摘录判断歧义，提交仍核对原卡身份和来源。
struct AttachmentTarget: Equatable {
    let id: UUID
    let source: CardSource
    // 不同的手写副本可以来自同一页的同一区域，坐标不足以区分它们。
    private let sourceInkID: UUID?
    let label: String

    init(_ card: ReadingCard) {
        id = card.id
        source = card.source
        sourceInkID = source.text == nil ? card.attachments.first?.id : nil
        let text = source.text?.quote ?? card.customTitle ?? source.title
        let excerpt = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let preview = excerpt.count > 24 ? String(excerpt.prefix(24)) + "…" : excerpt
        label = "第 \(source.page.index + 1) 页 · \(preview)"
    }
}

enum AttachmentChange {
    case create(InkAttachment)
    case append(UUID, InkAttachment)
    case replace(UUID, UUID, InkAttachment)

    var attachment: InkAttachment {
        switch self {
        case .create(let copy), .append(_, let copy), .replace(_, _, let copy): copy
        }
    }
}

enum AttachmentEditor {
    static func applying(_ change: AttachmentChange, to cards: ChapterCards, newCardID: UUID = UUID()) throws -> ChapterCards {
        var next = cards
        var copy = change.attachment
        guard copy.valid, cards.items.allSatisfy({ $0.source.page.bookID == copy.page.bookID }) else {
            throw LibraryError.damaged
        }
        copy.id = UUID()
        switch change {
        case .create:
            var card = ReadingCard(id: newCardID, source: .ink(copy.page, copy.region))
            card.attachments = [copy]
            next.insert(card)
        case .append(let id, _):
            guard cards[id] != nil else { throw LibraryError.damaged }
            next.update(id) { $0.attachments.append(copy) }
        case .replace(let id, let target, _):
            guard let index = cards[id]?.attachments.firstIndex(where: { $0.id == target }) else { throw LibraryError.damaged }
            copy.id = target
            next.update(id) {
                $0.attachments[index] = copy
                if index == 0, case .ink = $0.source { $0.source = .ink(copy.page, copy.region) }
            }
            next.sort()
        }
        return next
    }
}

extension ReaderSession {
    private static let retryLoop = "没有圈到完整笔画，请在同一页重新圈选"

    var quickCopyTarget: AttachmentTarget? {
        guard case .cardSource(let target) = focusOrigin, focusedCardID == target.id,
              let card = record.cards[target.id], card.source.text?.needsReview != true,
              AttachmentTarget(card) == target,
              let page = attachmentPreview?.page, page.bookID == book?.id, card.source.page.bookID == page.bookID,
              let chapter, chapter.pages.contains(page.index), chapter.pages.contains(card.source.page.index) else { return nil }
        let ambiguous = record.cards.items.contains {
            $0.id != target.id && $0.source.page == card.source.page && AttachmentTarget($0).label == target.label
        }
        return ambiguous ? nil : target
    }

    func beginLasso() {
        guard !busy, !readOnly, !attachmentSaving, tools.activity == .idle, tools.mode == .write else { return }
        if tools.current == .lasso { cancelAttachment(); return }
        tools.panel = nil
        toolBeforeLasso = tools
        tools.choose(.lasso)
        controller?.refreshTools()
    }

    func finishLoop(drawing: PKDrawing, polygon: [CGPoint], page: PageKey, geometry: PageGeometry) {
        guard tools.current == .lasso, book?.id == page.bookID, !readOnly, !busy, attachmentPreview == nil else { return }
        let selected = StrokeSelection.indices(in: drawing, polygon: polygon, geometry: geometry)
        if selected.isEmpty, geometry.valid, !polygon.isEmpty, polygon.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) {
            tools.activity = .idle
            notice(Self.retryLoop)
            return
        }
        guard let copy = try? InkAttachment.copy(from: drawing, indices: selected, page: page, geometry: geometry) else {
            notice("请在同一页圈住完整笔画，跨页笔画需重画")
            cancelAttachment()
            return
        }
        if toast == Self.retryLoop { toast = nil }
        tools.activity = .lasso
        attachmentStrokeCount = selected.count
        attachmentPreview = copy
    }

    func cancelAttachment() {
        guard !attachmentSaving else { return }
        if toast == Self.retryLoop { toast = nil }
        attachmentPreview = nil
        attachmentStrokeCount = 0
        if let previous = toolBeforeLasso {
            tools = previous
        } else if tools.current == .lasso {
            tools.activity = .idle
            tools.choose(tools.lastInk)
        }
        toolBeforeLasso = nil
        controller?.refreshTools()
    }
}
