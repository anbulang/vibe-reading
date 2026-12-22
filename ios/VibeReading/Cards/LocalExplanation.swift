import Foundation

struct ExplanationRequest: Sendable {
    let bookID: String
    let cardID: UUID
    let requestID: UUID
    let quote: String
    let question: String?
}

protocol ExplanationProviding: Sendable {
    func reply(to request: ExplanationRequest) async throws -> String
}

extension ReadingCard {
    /// 仅在展示本地占位消息时补充当前标记状态，不改动原始会话。
    func displayText(for message: CardConversation.Message, saveFailed: Bool) -> String {
        guard message.role == .assistant, message.text == LocalExplanation.missingExcerpt else { return message.text }
        guard source.text != nil else { return "这份手写暂无示例" }
        if saveFailed { return "本段暂无示例，修改尚未保存" }
        if displayHighlight != nil { return "本段暂无示例，标记已保留" }
        return highlightPreference == .removed ? "本段暂无示例，高亮已去掉" : "本段暂无示例，未添加高亮"
    }
}

struct LocalExplanation: ExplanationProviding {
    static let missingExcerpt = "此选段暂无模拟解释"
    static let missingAnswer = "这个问题暂无模拟解答"

    // 同时识别旧版已落盘的两条本地占位回复。
    static func providesContent(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        text != missingExcerpt && text != missingAnswer
    }

    enum Script {
        case window, stride

        init?(quote: String) {
            let text = quote.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // 只演示约定的例句、图号或代码参数，避免其他书里同形词触发虚假的讲解。
            let related = text.contains(/\b(tokens?|sliding windows?|next[- ]word|training samples?)\b/)
            let figure = text.wholeMatch(of: /(?:as shown in )?figure 2\.13[\s.,:!?…]*/) != nil
                || (related && text.contains(/\bfigure 2\.13\b(?!\.\d)/))
            if text.contains(/\bthe targets are shifted by one token\b/) || figure {
                self = .window
            } else if text.wholeMatch(of: /stride(?:\s*=\s*\d+)?[.,]?/) != nil
                        || text.contains(/\b(?:a short stride keeps more overlap|a longer stride skips more starting positions)\b/)
                        || (related && text.contains(/\bstride\b/)) {
                self = .stride
            } else { return nil }
        }
        var title: String {
            switch self {
            case .window: "为什么要错开一位？"
            case .stride: "步长改变了什么？"
            }
        }
    }

    func reply(to request: ExplanationRequest) async throws -> String {
        try Task.checkCancellation()
        guard let script = Script(quote: request.quote) else { return Self.missingExcerpt }
        if let question = request.question {
            let compact = question.filter { !$0.isWhitespace && !$0.isPunctuation }
            guard ["步长是2呢", "步长为2呢", "步长是2", "步长为2"].contains(compact) else {
                return Self.missingAnswer
            }
            return "窗口向前移动两个位置。\n举例，步长为 2 时，从 A 移到 C，首个预测目标变为 D。"
        }
        switch script {
        case .window:
            return "每个位置都要预测下一个词元。\n举例，输入 A、B、C、D，对应的目标就是 B、C、D、E。"
        case .stride:
            return "步长决定下一组从哪里开始。举例，步长为 1 时，窗口每次向前移动一个词元。"
        }
    }
}
