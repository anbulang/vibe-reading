import PDFKit
import XCTest
@testable import VibeReading

@MainActor
final class CloudPresentationTests: CloudPDFTestCase {
    func testCredentialAndPermissionErrorsPointToTheSharedSettingsPage() {
        for error in [CloudError.invalidKey, .authentication, .disabled] {
            XCTAssertTrue(error.message.contains("设置"), error.message)
            XCTAssertTrue(error.message.contains("AI 与模型"), error.message)
        }
    }

    func testCitationsIdentifyTheActualSelectionWhenOnlyTheSecondSourceOrReversedSourcesAreReturned() throws {
        let book = try makeBook(lines: ["温室阈值\n温室夜间低于12度才启动。"])
        let selected = try text("阈值", in: book)
        let related = try text("温室夜间低于12度才启动。", in: book)
        let origin = CloudOrigin(source: .init(book: book, anchor: selected),
                                 service: .init(root: "https://books.invalid", credentialID: UUID()))
        let prompt = CloudPrompt(origin: origin, readerID: nil, selectionOnly: false)
        var message = CardConversation.Message(role: .assistant, text: "气温低于12度才启动 [2]。",
                                               cloud: prompt, sources: [related])
        XCTAssertEqual(message.citations.map(\.title), ["原文"])
        XCTAssertEqual(message.citations.map(\.anchor.quote), ["温室夜间低于12度才启动。"])
        message.sources = [related, selected]
        XCTAssertEqual(message.citations.map(\.title), ["原文", "选段"])
        XCTAssertEqual(message.citations.map(\.anchor.quote), ["温室夜间低于12度才启动。", "阈值"])
        message.cloud = nil
        XCTAssertTrue(message.citations.isEmpty, "旧模拟回复不能借用其他消息的引文")
    }

    func testReferenceRequiresTheRecordedBookPageAndLineEvenWhenWordsRepeat() throws {
        let book = try makeBook(lines: ["阈值", "实验\n阈值", "其他"])
        let document = try XCTUnwrap(PDFDocument(url: book.url))
        let source = try text("阈值", in: book, page: 1)
        XCTAssertTrue(source.canLocate(in: document, bookID: book.id))
        XCTAssertFalse(source.canLocate(in: document, bookID: "other"))
        var stale = source
        stale.rects = try text("阈值", in: book).rects
        XCTAssertFalse(stale.canLocate(in: document, bookID: book.id))
        stale = source
        stale.page = .init(bookID: book.id, index: 9)
        XCTAssertFalse(stale.canLocate(in: document, bookID: book.id))
        stale = source
        stale.ranges = [NSRange(location: 0, length: 2)]
        XCTAssertFalse(stale.canLocate(in: document, bookID: book.id))
        stale = source
        stale.needsReview = true
        XCTAssertFalse(stale.canLocate(in: document, bookID: book.id))
    }

    func testModeDistinguishesFirstChoiceFromLocalHistoryAndClosedCloudHistory() throws {
        let book = try makeBook(lines: ["温室阈值"])
        let anchor = try text("阈值", in: book)
        let settings = CloudSettings()
        var card = ReadingCard(id: UUID(), source: .text(anchor))
        XCTAssertEqual(card.conversationMode(settings), .choose)
        try settings.disable()
        XCTAssertEqual(card.conversationMode(settings), .local)
        card.conversation.append(.assistant, text: "旧示例", quote: "阈值")
        try settings.save(root: "https://a.invalid", model: "sample", key: "synthetic")
        let grant = try settings.enable()
        XCTAssertEqual(card.conversationMode(settings), .local)
        let origin = CloudOrigin(source: .init(book: book, anchor: anchor), service: grant.service)
        _ = try XCTUnwrap(card.conversation.startCloud(cardID: card.id, origin: origin, action: .explain))
        XCTAssertEqual(card.conversationMode(settings), .cloud)
        card.conversation.interrupt()
        try settings.disable()
        XCTAssertEqual(card.conversationMode(settings), .closed)
        try settings.save(root: "https://b.invalid", model: "sample", key: "synthetic")
        try settings.enable()
        XCTAssertEqual(card.conversationMode(settings), .newService)
    }
}
