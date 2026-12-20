import XCTest
@testable import VibeReading

@MainActor
final class LocalExplanationTests: XCTestCase {
    func reply(_ quote: String, question: String? = nil) async throws -> String {
        let request = ExplanationRequest(bookID: "test", cardID: UUID(), requestID: UUID(), quote: quote, question: question)
        return try await LocalExplanation().reply(to: request)
    }

    func testUnsupportedExcerptIsExplicit() async throws {
        let result = try await reply("A foreign paragraph")
        let followUp = try await reply("stride", question: "今天从哪里来？")
        let mismatch = try await reply("A foreign paragraph", question: "步长是 2 呢？")
        XCTAssertEqual(result, "此选段暂无模拟解释")
        XCTAssertEqual(mismatch, result)
        XCTAssertEqual(followUp, "这个问题暂无模拟解答")
    }

    func testMissingExampleDoesNotClaimADeletedOrUnsavedHighlightIsKept() {
        let reply = CardConversation.Message(role: .assistant, text: LocalExplanation.missingExcerpt)
        var card = ReadingCard(id: UUID(), source: .text(CardSample.anchor()))
        card.conversation.messages = [reply]
        XCTAssertEqual(card.displayText(for: reply, saveFailed: false), "本段暂无示例，未添加高亮")
        card.mark(.green)
        XCTAssertEqual(card.displayText(for: reply, saveFailed: false), "本段暂无示例，标记已保留")
        XCTAssertEqual(card.displayText(for: reply, saveFailed: true), "本段暂无示例，修改尚未保存")
        card.highlight = nil
        card.highlightPreference = .removed
        XCTAssertEqual(card.displayText(for: reply, saveFailed: false), "本段暂无示例，高亮已去掉")
        XCTAssertFalse(card.hasExplanation)
        XCTAssertEqual(card.chat?.messages.first?.text, LocalExplanation.missingExcerpt)
        let question = CardConversation.Message(role: .reader, text: LocalExplanation.missingExcerpt)
        XCTAssertEqual(card.displayText(for: question, saveFailed: false), question.text)
    }

    func testUnrelatedFigureNumbersAndRunningNeverGetTokenExamples() async throws {
        for quote in ["Figure 2.130", "Figure 2.13a", "Her running stride was confident.",
                      "Figure 2.13 shows a penguin.", "The targets are shifted by one tokenizer."] {
            let result = try await reply(quote)
            XCTAssertNil(LocalExplanation.Script(quote: quote), quote)
            XCTAssertEqual(result, "此选段暂无模拟解释", quote)
        }
        for quote in ["Figure 2.13", "A short stride keeps more overlap.",
                      "A longer stride skips more starting positions.", "stride = 2", "STRIDE"] {
            XCTAssertNotNil(LocalExplanation.Script(quote: quote), quote)
        }
    }

    func testExamplesAreMatchedAndLabelled() async throws {
        let initial = try await reply("The targets are shifted by one token.")
        let example = try await reply("As shown in Figure 2.13, ...")
        let second = try await reply("stride", question: "步长是 2 呢？")
        let stride = try await reply("stride")
        XCTAssertTrue(initial.contains("举例"))
        XCTAssertTrue(example.contains("举例"))
        XCTAssertTrue(second.contains("2"))
        XCTAssertTrue(stride.contains("步长决定下一组从哪里开始"))
    }
}
