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

struct LocalExplanation: ExplanationProviding {
    enum Script {
        case window, stride

        init?(quote: String) {
            let text = quote.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if text.contains("the targets are shifted by one token") || text.contains("figure 2.13") {
                self = .window
            } else if text.split(whereSeparator: { !$0.isLetter }).contains("stride") {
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
        guard let script = Script(quote: request.quote) else { return "此选段暂无模拟解释" }
        if let question = request.question {
            let compact = question.filter { !$0.isWhitespace && !$0.isPunctuation }
            guard ["步长是2呢", "步长为2呢", "步长是2", "步长为2"].contains(compact) else {
                return "这个问题暂无模拟解答"
            }
            return "步长为 2 时，窗口向前移动两个位置。\n\n举例，上一组从 A 开始，下一组就从 C 开始，首个预测目标是 D。"
        }
        switch script {
        case .window:
            return "每个位置都要预测下一个词元。把目标向后错开一位，就能一一对应。\n\n举例，输入是 A、B、C、D，目标就是 B、C、D、E。"
        case .stride:
            return "步长决定下一组从哪里开始。举例，步长为 1 时，窗口每次向前移动一个词元。"
        }
    }
}
