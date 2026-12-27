import Foundation

/// 只存回到原卡和原文所需的索引，消息与笔迹始终从当前原卡读取。
struct ChapterMaterials: Codable, Equatable, Sendable {
    struct Message: Codable, Equatable, Sendable, Identifiable {
        enum Kind: String, Codable { case question, answer, example }
        let id: UUID
        let kind: Kind
        let questionID: UUID?
        let correctionOf: UUID?
        let needsReview: Bool
    }

    struct Card: Codable, Equatable, Sendable, Identifiable {
        let id: UUID
        let needsReview: Bool
        let attachmentIDs: [UUID]
        let messages: [Message]

        var unansweredIDs: [UUID] {
            let answered = Set(messages.filter { !$0.needsReview }.compactMap(\.questionID))
            return messages.filter { $0.kind == .question && !answered.contains($0.id) }.map(\.id)
        }
    }

    struct Section: Codable, Equatable, Sendable, Identifiable {
        let source: ChapterOutline.Source
        var cards: [Card] = []
        var id: String { source.id }
        var expanded: Bool { !cards.isEmpty }
    }

    let bookID: String
    let chapter: String
    let pages: Range<Int>
    let chapterVerified: Bool
    let sections: [Section]

    static func hasContentBesidesTitle(_ card: ReadingCard, attachments: [UUID], messages: [Message]) -> Bool {
        card.acceptedSupplement != nil || card.highlight != nil || card.note?.libraryNameKey.isEmpty == false
            || !attachments.isEmpty || !messages.isEmpty
    }

    static func make(outline: ChapterOutline, cards: ChapterCards) -> Self {
        let chapter = outline.chapter
        func inChapter(_ page: PageKey) -> Bool {
            page.bookID == outline.book.id && chapter.pages.contains(page.index)
        }
        var sections = outline.sources.map { Section(source: $0) }
        var unplaced: [Int: [Card]] = [:]
        for card in cards.items where inChapter(card.source.page) {
            let page = card.source.page.index
            let attachments = card.attachments.filter { inChapter($0.page) && $0.valid }.map(\.id)
            let located = card.source.text.map(outline.matches) ?? true
            let messages = history(card, outline: outline, located: located)
            guard card.customTitle?.libraryNameKey.isEmpty == false
                || hasContentBesidesTitle(card, attachments: attachments, messages: messages) else { continue }

            let index: Int?
            switch card.source {
            case .text(let anchor):
                index = located ? outline.sources.firstIndex { $0.contains(anchor) } : nil
            case .ink(let key, let box):
                let candidates = outline.sources.indices.filter { outline.sources[$0].pages.contains(page) }
                let copy = card.attachments.first
                index = candidates.count == 1 && copy?.valid == true && copy?.page == key && copy?.region == box
                    ? candidates.first : nil
            }
            let uncertain = index.map { outline.sources[$0].heading != nil && outline.sources[$0].needsReview } ?? true
            let item = Card(id: card.id, needsReview: uncertain,
                            attachmentIDs: attachments, messages: messages)
            if let index, !uncertain {
                sections[index].cards.append(item)
            } else {
                unplaced[page, default: []].append(item)
            }
        }
        // 选段跨节、位置失效和同页多节的手写不猜归属，也不丢掉原卡。
        for page in unplaced.keys.sorted() {
            let source = ChapterOutline.Source(title: chapter.title, pages: page..<(page + 1), startOffset: 0,
                                               endOffset: nil, heading: nil, depth: 0, needsReview: true)
            if let existing = sections.firstIndex(where: { $0.source == source }) {
                sections[existing].cards += unplaced[page] ?? []
            } else {
                sections.append(Section(source: source, cards: unplaced[page] ?? []))
            }
        }
        return Self(bookID: outline.book.id, chapter: chapter.title, pages: chapter.pages,
                    chapterVerified: outline.chapterVerified, sections: sections)
    }

    private static func history(_ card: ReadingCard, outline: ChapterOutline, located: Bool) -> [Message] {
        let history = card.conversation.messages
        var result: [Message] = []
        var excerpt: String?
        var previousAnswer: CardConversation.Message?
        var verifiedQuestion: UUID?
        let source = card.source.text.map { CloudSource(book: outline.book, anchor: $0) }
        for (i, message) in history.enumerated() {
            excerpt = message.excerpt ?? excerpt
            guard !message.text.libraryNameKey.isEmpty else { continue }
            var review = !located || (excerpt != nil && excerpt != card.source.text?.quote)
            if let prompt = message.cloud {
                review = review || !outline.chapterVerified || prompt.origin.source != source
            }
            // 消息本身没有「替代」字段。仅采信明确指向上一条回答、来源相同的声明。
            var correctionOf: UUID?
            let text = message.text.libraryNameKey
            let declaration = text.prefixMatch(of: /(?:更正|纠正)(?:上一条回答)?[：:]/) != nil
            if declaration, !review, let old = previousAnswer, old.cloud?.origin == message.cloud?.origin,
               text.prefixMatch(of: /(?:更正|纠正)上一条回答[：:]\s*\S/) != nil {
                correctionOf = old.id
            }
            let ambiguousCorrection = declaration && correctionOf == nil
            if message.role == .reader {
                let mismatched = message.cloud.map { $0.readerID != message.id } ?? false
                // 更正指向存疑不代表读者问题来源有误，仍可关联同轮有效回答。
                verifiedQuestion = review || mismatched ? nil : message.id
                result.append(Message(id: message.id, kind: .question, questionID: nil,
                                      correctionOf: mismatched ? nil : correctionOf,
                                      needsReview: review || mismatched || ambiguousCorrection))
                continue
            }
            guard message.isExplanation else {
                previousAnswer = nil
                continue
            }
            let prior = i > 0 ? history[i - 1] : nil
            let reader = prior?.role == .reader ? prior : nil
            let questionID: UUID?
            if let prompt = message.cloud {
                questionID = prompt.readerID
                review = review || message.sources?.allSatisfy(outline.matches) != true
            } else {
                questionID = reader?.id
            }
            let linked = questionID != nil && questionID == reader?.id && reader?.cloud == message.cloud
                && verifiedQuestion == questionID
            if ambiguousCorrection || (questionID != nil && !linked) { review = true }

            result.append(Message(id: message.id, kind: message.cloud == nil ? .example : .answer,
                                  questionID: linked ? questionID : nil, correctionOf: review ? nil : correctionOf,
                                  needsReview: review))
            previousAnswer = review ? nil : message
        }
        return result
    }
}
