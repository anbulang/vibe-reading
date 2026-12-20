import PencilKit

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
    static func applying(_ change: AttachmentChange, to cards: ChapterCards) throws -> ChapterCards {
        var next = cards
        var copy = change.attachment
        guard copy.valid, cards.items.allSatisfy({ $0.source.page.bookID == copy.page.bookID }) else {
            throw LibraryError.damaged
        }
        copy.id = UUID()
        switch change {
        case .create:
            var card = ReadingCard(id: UUID(), source: .ink(copy.page, copy.region))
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
        guard let copy = try? InkAttachment.copy(from: drawing, indices: selected, page: page, geometry: geometry) else {
            notice("请在同一页圈住完整笔画，跨页笔画需重画")
            cancelAttachment()
            return
        }
        tools.activity = .lasso
        attachmentPreview = copy
    }

    func cancelAttachment() {
        guard !attachmentSaving else { return }
        attachmentPreview = nil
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
