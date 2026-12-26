import CryptoKit
import Foundation

/// 仅比较参与本章整理的原始值。临时 OCR、授权、滚动和聊天状态都不改变材料版本。
struct OrganizationInput: Sendable {
    struct Content: Encodable, Equatable, Sendable {
        let bookID: String
        let title: String
        let chapter: String
        let pages: Range<Int>
        let needsReview: Bool
        let supplements: Bool
        let cards: [ReadingCard]
    }

    func versioned() async throws -> (Content, String) {
        try Task.checkCancellation()
        let snapshot = content
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let version = try Data(SHA256.hash(data: encoder.encode(snapshot))).base64EncodedString()
        return (snapshot, version)
    }

    struct Prepared: Sendable {
        let materials: ChapterMaterials
        let recognized: [InkAttachment]
        let evidence: OrganizationEvidence?
    }

    let book: Book
    let chapter: Chapter
    let cards: ChapterCards
    let supplements: Bool

    var content: Content {
        let included = cards.items.compactMap { card -> ReadingCard? in
            guard card.source.page.bookID == book.id, chapter.pages.contains(card.source.page.index) else { return nil }
            var value = card
            value.highlight = card.highlight == nil ? nil : .yellow
            value.highlightPreference = nil
            value.attachments = card.attachments.filter {
                $0.page.bookID == book.id && chapter.pages.contains($0.page.index) && $0.valid
            }
            let messages = card.conversation.messages.filter {
                $0.role == .reader ? !$0.text.libraryNameKey.isEmpty : $0.isExplanation
            }
            value.chat = messages.isEmpty ? nil : CardConversation(messages: messages)
            guard value.acceptedSupplement != nil || value.highlight != nil || value.customTitle?.libraryNameKey.isEmpty == false
                || value.note?.libraryNameKey.isEmpty == false || !value.attachments.isEmpty || !messages.isEmpty
            else { return nil }
            return value
        }
        return Content(bookID: book.id, title: book.title, chapter: chapter.title, pages: chapter.pages,
                       needsReview: chapter.needsReview, supplements: supplements, cards: included)
    }

    // 非隔离异步函数。PDFKit 文档及其选段只在这个任务内使用，跨队列传原卡和索引值。
    func prepare(service: CloudService?, recognize: OrganizationCoordinator.Recognize) async throws -> Prepared {
        let outline = try ChapterOutline.read(book: book, chapter: chapter)
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        var projection = cards
        var recognized: [InkAttachment] = []
        for card in materials.sections.flatMap(\.cards) where !card.attachmentIDs.isEmpty {
            guard let original = cards[card.id] else { continue }
            var copies = original.attachments
            for i in copies.indices where copies[i].inkOnly != true && copies[i].recognizedText == nil
                && card.attachmentIDs.contains(copies[i].id) {
                try Task.checkCancellation()
                if let text = try? await recognize(copies[i]) {
                    copies[i].recognizedText = text
                    recognized.append(copies[i])
                }
            }
            projection.update(card.id) { $0.attachments = copies }
        }
        try Task.checkCancellation()
        let evidence = try service.flatMap {
            try OrganizationEvidence.make(outline: outline, materials: materials, cards: projection,
                                          supplements: supplements, service: $0)
        }
        return Prepared(materials: materials, recognized: recognized, evidence: evidence)
    }

    /// 预览按需重建。整书卡片仅用于排除分章后仍附在其他卡上的笔画。
    func suggestions(store: ReaderStore, ignored: Set<String>,
                     recognize: OrganizationCoordinator.Recognize) async throws -> [InkCandidate] {
        var result: [InkCandidate] = []
        for index in chapter.pages {
            try Task.checkCancellation()
            let page = PageKey(bookID: book.id, index: index)
            guard let ink = try await store.inkForEditing(page) else { continue }
            for candidate in try ChapterInk.candidates(page: page, ink: ink, cards: cards, ignored: ignored) {
                try Task.checkCancellation()
                var copy = candidate.copy
                copy.recognizedText = try? await recognize(copy)
                result.append(.init(id: candidate.id, revision: candidate.revision,
                                    strokeIDs: candidate.strokeIDs, copy: copy))
            }
        }
        try Task.checkCancellation()
        return result
    }
}
