import Foundation

enum ChapterMapCardSource: String, Sendable {
    case excerpt = "原书摘录"
    case question = "我的提问"
    case handwriting = "我的手写"
    case accepted = "AI 补充 · 已采纳"
    case excerptTitle = "摘录 · 我的标题"
    case handwritingTitle = "手写 · 我的标题"
}

extension ChapterMap.Card {
    /// 投影时已按收录顺序配对消息。只取最后一条读者提问，不为每张卡建立整段对话。
    var lastCollectedQuestion: String? {
        let messages = original.conversation.messages
        guard let index = entry.messages.lastIndex(where: { $0.kind == .question }),
              messages.indices.contains(index), messages[index].id == entry.messages[index].id,
              messages[index].role == .reader else { return nil }
        return ReadingCard.cleanedField(messages[index].text)
    }
}

/// 展开材料时的卡面，只使用脑图已经核对的原卡与收录索引。
struct ChapterMapCardContent {
    let source: ChapterMapCardSource
    let title: String?
    let text: String?
    let highlight: HighlightColor?
    let ink: InkAttachment?
    let note: String?
    let page: Int
    let attachmentCount, messageCount: Int
    let unanswered, needsReview: Bool

    var overviewHeading: String? { title ?? text }

    var metadata: [String] {
        var labels: [String] = []
        if needsReview { labels.append("待核对") }
        if attachmentCount > 0 { labels.append("手写 \(attachmentCount) 份") }
        if messageCount > 0 { labels.append("对话 \(messageCount) 条") }
        if unanswered { labels.append("未答") }
        return labels
    }

    func overviewLabel(at position: String, level: ChapterMapPresentation) -> String {
        var parts = [position, source.rawValue, overviewHeading].compactMap { $0 }
        if level.structureOnly && level.showCardTitles { parts += metadata }
        return parts.joined(separator: " · ")
    }

    init(_ card: ChapterMap.Card) {
        let original = card.original
        let supplement = original.acceptedSupplement
        let quote = card.source.text?.quote
        if supplement != nil {
            source = .accepted
            text = quote
            ink = nil
        } else if quote == nil {
            source = .handwriting
            text = nil
            ink = original.attachments.first
        } else if let question = card.lastCollectedQuestion {
            source = .question
            text = question
            ink = nil
        } else {
            source = .excerpt
            text = quote
            ink = nil
        }
        let heading = original.customTitle.flatMap(ReadingCard.cleanedField) ?? supplement?.title
        title = heading == text ? nil : heading
        highlight = source == .excerpt || source == .accepted ? original.displayHighlight : nil
        note = original.note.flatMap(ReadingCard.cleanedField)
        page = card.source.page.index + 1
        attachmentCount = card.entry.attachmentIDs.count
        messageCount = card.entry.messages.count
        unanswered = !card.entry.unansweredIDs.isEmpty
        needsReview = card.groupingNeedsReview
    }
}
