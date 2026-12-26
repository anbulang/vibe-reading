import XCTest
@testable import VibeReading

@MainActor
final class OrganizationCloudTests: CloudPDFTestCase {
    private let storage = OrganizationStorage()
    private let root = "https://books.invalid/v2"

    private func configured(_ transport: @escaping CloudTransport = { _ in
        XCTFail("未明确发送不应联网")
        throw CloudError.offline
    }) throws -> CloudSettings {
        let settings = CloudSettings(storage: storage, transport: transport)
        try settings.save(root: root, model: "one", key: "synthetic-A")
        return settings
    }

    func testChatConsentNeverEnablesOrganization() throws {
        let settings = try configured()
        let chat = try settings.enable()
        XCTAssertNil(settings.organizationAuthorization)
        // #11 的偏好只包含这五项。升级不能影响原卡权限。
        storage.preferences = try JSONSerialization.data(withJSONObject: [
            "root": root, "credentialID": chat.service.credentialID.uuidString, "model": "one",
            "enabled": true, "localOnly": false
        ])
        let restored = CloudSettings(storage: storage)
        XCTAssertEqual(restored.authorization?.service, chat.service)
        XCTAssertNil(restored.organizationAuthorization)
        XCTAssertTrue(restored.supplementsEnabled)
    }

    func testOrganizationAndSupplementsPersistIndependentlyOfChat() throws {
        let settings = try configured()
        try settings.disable()
        let first = try settings.enableOrganization()
        try settings.setSupplementsEnabled(false)
        let restored = CloudSettings(storage: storage)
        XCTAssertNil(restored.authorization)
        XCTAssertTrue(restored.localOnly)
        XCTAssertEqual(restored.organizationAuthorization?.service, first.service)
        XCTAssertNotEqual(restored.organizationAuthorization, first)
        XCTAssertFalse(restored.supplementsEnabled)
        let current = try XCTUnwrap(restored.organizationAuthorization)
        try restored.enable()
        try restored.disable()
        XCTAssertEqual(restored.organizationAuthorization, current)
        let chat = try restored.enable()
        try restored.disableOrganization()
        XCTAssertEqual(restored.authorization, chat)
        XCTAssertNil(CloudSettings(storage: storage).organizationAuthorization)
        try restored.setSupplementsEnabled(true)
        XCTAssertNil(restored.organizationAuthorization)
    }

    func testChangingModelKeyOrAddressAndDeletingKeyRevokeBothGrants() throws {
        let settings = try configured()
        var cancelled = 0
        settings.onOrganizationRevoke = { cancelled += 1 }
        for step in 0...3 {
            _ = try settings.enableOrganization()
            _ = try settings.enable()
            switch step {
            case 0: try settings.save(root: root, model: "two")
            case 1: try settings.save(root: root, model: "two", key: "synthetic-B")
            case 2: try settings.save(root: root + "/other", model: "two", key: "synthetic-C")
            default: try settings.deleteKey()
            }
            for state in [settings, CloudSettings(storage: storage)] {
                XCTAssertNil(state.organizationAuthorization)
                XCTAssertNil(state.authorization)
            }
            XCTAssertEqual(cancelled, step + 1)
        }
        XCTAssertThrowsError(try settings.enableOrganization())
    }

    func testPreferenceFailureCannotEnableOrSilentlyRestoreRevokedOrganization() throws {
        let settings = try configured()
        let chat = try settings.enable()
        storage.canSave = false
        XCTAssertThrowsError(try settings.enableOrganization())
        XCTAssertNil(settings.organizationAuthorization)
        XCTAssertThrowsError(try settings.setSupplementsEnabled(false))
        XCTAssertTrue(settings.supplementsEnabled)
        storage.canSave = true
        _ = try settings.enableOrganization()
        storage.canSave = false
        XCTAssertThrowsError(try settings.disableOrganization())
        XCTAssertNil(settings.organizationAuthorization)
        XCTAssertEqual(settings.authorization, chat)
        XCTAssertTrue(settings.needsOrganizationDisableRetry)
        XCTAssertFalse(settings.needsDisableRetry)
        let restored = CloudSettings(storage: storage)
        XCTAssertNil(restored.organizationAuthorization)
        XCTAssertEqual(restored.authorization?.service, chat.service)
        storage.canSave = true
        try settings.disableOrganization()
        XCTAssertFalse(settings.needsOrganizationDisableRetry)
        try settings.enableOrganization()
        XCTAssertNotNil(CloudSettings(storage: storage).organizationAuthorization)
    }
}

@MainActor
private final class OrganizationStorage: CloudStorage {
    var canSave = true
    private var data: Data?
    var preferences: Data? {
        get { data }
        set { if canSave { data = newValue } }
    }
    var secret: Data?
    func readCredential() throws -> Data? { secret }
    func writeCredential(_ data: Data?) throws { secret = data }
}

extension OrganizationCloudTests {
    private static func response(_ content: String, finish: String = "stop") throws -> (Data, Int) {
        let message = ["role": "assistant", "content": content]
        return (try JSONSerialization.data(withJSONObject: [
            "choices": [["finish_reason": finish, "message": message]]
        ]), 200)
    }

    private static let summary = #"{"items":[{"kind":"summary","title":"测量","summary":"读者关注测量值。","sources":[1]}]}"#

    private func prepare(_ book: Book, _ cards: ChapterCards, _ settings: CloudSettings) throws -> OrganizationEvidence? {
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        return try OrganizationEvidence.make(outline: outline, materials: .make(outline: outline, cards: cards),
                                             cards: cards, supplements: settings.supplementsEnabled,
                                             service: XCTUnwrap(settings.service))
    }

    private func sample(_ settings: CloudSettings) throws -> OrganizationEvidence {
        let book = try makeBook(lines: ["Measuring temperature.\nLeave this definition here."])
        var cards = ChapterCards()
        _ = try cards.upsert(text("Measuring", in: book), action: .mark(.green))
        return try XCTUnwrap(prepare(book, cards, settings))
    }

    private func copy(in book: Book, page: Int, recognition: String) -> InkAttachment {
        let box = CGRect(x: 0, y: 0, width: 700, height: 800)
        return InkAttachment(page: PageKey(bookID: book.id, index: page),
                             region: CGRect(x: 100, y: 600, width: 80, height: 40),
                             geometry: .init(canvasToPage: .identity, crop: box, rotation: 0),
                             drawingData: Data("binary-ink".utf8), recognizedText: recognition)
    }

    private func ask(_ question: String, answer: String, in book: Book, cards: inout ChapterCards,
                     id: UUID, service: CloudService) throws {
        var chat = try XCTUnwrap(cards[id]?.conversation)
        let anchor = try XCTUnwrap(cards[id]?.source.text)
        let origin = CloudOrigin(source: .init(book: book, anchor: anchor), service: service)
        chat.draft = question
        let request = try XCTUnwrap(chat.startCloud(cardID: id, origin: origin, action: .draft))
        cards.update(id) { $0.conversation = chat }
        let reply = CloudAnswer.explanation(text: answer, sources: [anchor])
        XCTAssertTrue(cards.receive(.init(request: request, result: .answer(reply))))
    }

    func testActualRequestIncludesOnlyVerifiedTextFromCurrentCardsAndReceiver() async throws {
        var requests = [URLRequest]()
        let settings = try configured { request in
            requests.append(request)
            return try Self.response(Self.summary)
        }
        var book = try makeBook(lines: [
            "2.1 First\nSelection of values.\nMore lines.",
            "2.2 Second\nSecond conclusion.\nKeep this paragraph.",
            "OUTSIDE"
        ], header: "/Users/test/PRIVATE-PATH.pdf")
        let first = try text("Selection", in: book)
        var cards = ChapterCards()
        let id = cards.upsert(first, action: .mark(.yellow))
        let service = try XCTUnwrap(settings.service)
        try ask("BEFORE-SPLIT", answer: "OLD-ANSWER", in: book, cards: &cards, id: id, service: service)
        book.chapters = [.init(title: "Temperature", pages: 0..<2), .init(title: "Elsewhere", pages: 2..<3)]
        try ask("OTHER-KEY", answer: "WRONG-KEY", in: book, cards: &cards, id: id,
                service: .init(root: root, credentialID: UUID()))
        try ask("OTHER-HOST", answer: "WRONG-HOST", in: book, cards: &cards, id: id,
                service: .init(root: "https://other.invalid", credentialID: service.credentialID))
        try ask("CURRENT-QUESTION", answer: "CURRENT-ANSWER", in: book, cards: &cards, id: id, service: service)
        let accepted = copy(in: book, page: 0, recognition: "ACCEPTED")
        let other = copy(in: book, page: 2, recognition: "REMOTE-INK")
        let candidate = copy(in: book, page: 0, recognition: "CANDIDATE")
        cards.update(id) {
            $0.conversation.append(.assistant, text: "EXAMPLE", quote: first.quote)
            $0.conversation.draft = "UNSENT"
            $0.note = "VERIFIED-NOTE"
            $0.attachments = [accepted, other]
        }
        let external = try cards.upsert(text("OUTSIDE", in: book, page: 2), action: .mark(.yellow))
        cards.update(external) { $0.note = "FOREIGN-NOTE" }
        try settings.save(root: root, model: "two")
        let grant = try settings.enableOrganization()
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, root + "/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic-A")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        for token in ["实验手册", "Lin", "Temperature", "First", "Selection", "VERIFIED-NOTE", "ACCEPTED",
                      "CURRENT-QUESTION", "CURRENT-ANSWER", "json_object"] {
            XCTAssertTrue(body.contains(token), token)
        }
        for secret in [book.id, book.url.lastPathComponent, id.uuidString, accepted.id.uuidString,
                       service.credentialID.uuidString, "PRIVATE-PATH", "EXAMPLE", "UNSENT", "OUTSIDE",
                       "REMOTE-INK", "FOREIGN-NOTE", "BEFORE-SPLIT", "OLD-ANSWER", "OTHER-KEY", "WRONG-KEY",
                       "OTHER-HOST", "WRONG-HOST", accepted.drawingData.base64EncodedString(),
                       try XCTUnwrap(candidate.recognizedText)] {
            XCTAssertFalse(body.contains(secret), secret)
        }
        XCTAssertEqual(result.items.first?.cardIDs, [id])
        XCTAssertEqual(result.items.first?.anchors, [first])
    }

    func testUnverifiedChapterStaleIndexAndUnlocatableCardStayLocal() throws {
        let settings = try configured()
        var book = try makeBook(lines: ["Alpha.\nBeta."])
        try settings.setSupplementsEnabled(false)
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Alpha", in: book), action: .mark(.green))
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let original = ChapterMaterials.make(outline: outline, cards: cards)
        cards.update(mark) { $0.source = .text(TextAnchor(page: $0.source.page, ranges: [], rects: [],
                                                        quote: "Alpha", needsReview: true)) }
        XCTAssertNil(try prepare(book, cards, settings))
        XCTAssertNil(try OrganizationEvidence.make(outline: outline, materials: original, cards: cards,
                                                  supplements: false, service: XCTUnwrap(settings.service)))
        book.chapterLoadFailed = true
        try settings.setSupplementsEnabled(true)
        XCTAssertNil(try prepare(book, cards, settings))
    }

    func testShortChapterRetainsBodyEvenAcrossMarksCopiesAndManualRetry() async throws {
        var bodies = [String]()
        let settings = try configured { request in
            bodies.append(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self))
            return try Self.response(Self.summary)
        }
        let grant = try settings.enableOrganization()
        var book = try makeBook(lines: ["Alpha signal.\nReserve sentence."], author: "/tmp/SENSITIVE")
        book.title = "本地 PDF · \(book.id.prefix(6).uppercased())"
        var cards = ChapterCards()
        let id = try cards.upsert(text("Alpha signal.", in: book), action: .mark(.green))
        let end = try text("Reserve sentence.", in: book)
        _ = cards.upsert(end, action: .mark(.yellow))
        cards.update(id) { $0.note = end.quote }
        for _ in 0..<2 {
            let evidence = try XCTUnwrap(prepare(book, cards, settings))
            let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
            XCTAssertTrue(result.partial)
        }
        XCTAssertEqual(bodies.count, 2)
        let body = bodies.joined()
        XCTAssertTrue(body.contains("Alpha signal."))
        for secret in ["Reserve sentence.", "SENSITIVE", String(book.id.prefix(6).uppercased())] {
            XCTAssertFalse(body.contains(secret))
        }
    }

    func testTextBudgetDoesNotPageOrRetryLargePersonalMaterials() async throws {
        var bodies = [Data]()
        let settings = try configured { request in
            bodies.append(try XCTUnwrap(request.httpBody))
            return try Self.response(Self.summary)
        }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: (1...30).map { "Reading \($0).\nMore lines \($0)." })
        var cards = ChapterCards()
        for i in 0..<30 {
            let id = try cards.upsert(text("Reading", in: book, page: i), action: .mark(.yellow))
            cards.update(id) { $0.note = String(repeating: "论", count: 600) + "END-\(i)" }
        }
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
        XCTAssertTrue(result.partial)
        XCTAssertEqual(bodies.count, 1)
        let body = String(decoding: try XCTUnwrap(bodies.first), as: UTF8.self)
        XCTAssertTrue(body.contains("END-0"))
        XCTAssertFalse(body.contains("END-29"))
        XCTAssertLessThanOrEqual(body.filter { $0 == "论" }.count, 8_000)
    }
}

extension OrganizationCloudTests {
    func testOnlySentIDsCanSupportAnItemAndRootedSupplementInUnmarkedSection() async throws {
        let settings = try configured { _ in
            try Self.response(#"""
            {"items":[
              {"kind":"summary","title":"读者问题","summary":"关注温控。","sources":[1,2],"page":99},
              {"kind":"supplement","title":"对照组","summary":"核对对照组。","sources":[4],"page":99},
              {"kind":"supplement","title":"重复","summary":"重复补充。","sources":[4]},
              {"kind":"supplement","title":"已标记","summary":"属于个人材料。","sources":[1]},
              {"kind":"summary","title":"跨节","summary":"不能挂靠。","sources":[1,4]},
              {"kind":"summary","title":"捏造","summary":"不能引用。","sources":[1,999]},
              {"kind":"summary","title":"空引用","summary":"没有来源。","sources":[]}
            ]}
            """#)
        }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: ["2.1 First\nAlpha.\n2.2 Second\nBeta.\nFinal statement."])
        let first = try text("Alpha.", in: book)
        let second = try text("Beta.", in: book)
        var cards = ChapterCards()
        let mark = cards.upsert(first, action: .mark(.green))
        try ask("温控如何？", answer: "低于十二度。", in: book, cards: &cards, id: mark, service: grant.service)
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
        XCTAssertTrue(result.partial)
        XCTAssertEqual(result.items.map(\.title), ["读者问题", "对照组"])
        XCTAssertEqual(result.items.map(\.anchors), [[first], [second]])
        XCTAssertEqual(result.items.first?.messageIDs, [try XCTUnwrap(cards[mark]?.conversation.messages.first?.id)])
        XCTAssertNotEqual(result.items.first?.sectionID, result.items.last?.sectionID)
    }

    func testNoCardsCanUseGroundedSupplementOnlyWhenEnabled() async throws {
        let settings = try configured { _ in
            try Self.response(#"{"items":[{"kind":"supplement","title":"对照","summary":"比较数据。","sources":[1]}]}"#)
        }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: ["2.1 First\nAlpha.\n2.2 Second\nBeta.\nAdditional context."])
        let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
        let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
        XCTAssertEqual(result.items.first?.anchors, [try text("Alpha.", in: book)])
        try settings.setSupplementsEnabled(false)
        XCTAssertNil(try prepare(book, ChapterCards(), settings))
    }

    func testSupplementsOffOmitsUnmarkedSectionsAndRejectsInventedSupplement() async throws {
        let settings = try configured { request in
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertTrue(body.contains("Alpha"))
            XCTAssertFalse(body.contains("UNMARKED"))
            return try Self.response(#"""
            {"items":[{"kind":"summary","title":"读者","summary":"标记了一句。","sources":[1]},
                      {"kind":"supplement","title":"补充","summary":"继续思考。","sources":[1]}]}
            """#)
        }
        let grant = try settings.enableOrganization()
        try settings.setSupplementsEnabled(false)
        let book = try makeBook(lines: ["2.1 First\nAlpha.\n2.2 UNMARKED\nUNMARKED BODY.\nFinal statement."])
        var cards = ChapterCards()
        _ = try cards.upsert(text("Alpha", in: book), action: .mark(.green))
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
        XCTAssertEqual(result.items.map(\.kind), [.summary])
    }

    func testMalformedTruncatedOrUnsupportedAnswersFailWithoutAutomaticRetries() async throws {
        var count = 0
        for (content, finish) in [
            ("  ", "stop"), ("not json", "stop"), (Self.summary, "length"),
            (#"{"items":[{"kind":"summary","title":"有名","summary":"  ","sources":[1]}]}"#, "stop"),
            (#"{"items":[{"kind":"summary","title":"过界","summary":"无依据。","sources":[42]}]}"#, "stop")
        ] {
            let settings = try configured { _ in
                count += 1
                return try Self.response(content, finish: finish)
            }
            let grant = try settings.enableOrganization()
            do {
                _ = try await settings.sendOrganization(sample(settings), authorization: grant) { true }
                XCTFail("不能接受该回复")
            } catch { XCTAssertEqual(error as? CloudError, .invalidResponse) }
        }
        XCTAssertEqual(count, 5)
    }

    func testChecksSourceReceiverKeyAndGrantAfterSuspendingBeforeSend() async throws {
        let settings = try configured()
        let chat = try settings.enable()
        let first = try settings.enableOrganization()
        let evidence = try sample(settings)
        func reject(_ grant: CloudAuthorization, _ errorExpected: CloudError,
                    _ check: @escaping @MainActor @Sendable () async -> Bool) async {
            do {
                _ = try await settings.sendOrganization(evidence, authorization: grant, beforeSend: check)
                XCTFail("发送前应拦截")
            } catch { XCTAssertEqual(error as? CloudError, errorExpected) }
        }
        await reject(chat, .disabled) { true }
        await reject(first, .invalidInput) { false }
        try settings.disableOrganization()
        let current = try settings.enableOrganization()
        await reject(first, .disabled) { true }
        let secret = storage.secret
        await reject(current, .invalidKey) { [storage] in
            storage.secret = nil
            return true
        }
        storage.secret = secret
        try settings.save(root: root, model: "one", key: "synthetic-B")
        let replacement = try settings.enableOrganization()
        await reject(replacement, .disabled) { true }
        let new = try sample(settings)
        storage.preferences = nil
        do {
            _ = try await settings.sendOrganization(new, authorization: replacement) { true }
            XCTFail("偏好已丢失")
        } catch { XCTAssertEqual(error as? CloudError, .disabled) }
    }

    func testLateReplyAfterRevokeAndReenableIsCancelled() async throws {
        let started = expectation(description: "受控传输开始")
        let finish = AsyncStream<Void>.makeStream()
        var cancelled = false
        let settings = try configured { _ in
            started.fulfill()
            for await _ in finish.stream { break }
            cancelled = Task.isCancelled
            return try Self.response(Self.summary)
        }
        let grant = try settings.enableOrganization()
        let evidence = try sample(settings)
        let task = Task { try await settings.sendOrganization(evidence, authorization: grant) { true } }
        await fulfillment(of: [started], timeout: 3)
        try settings.disableOrganization()
        try settings.enableOrganization()
        finish.continuation.finish()
        do {
            _ = try await task.value
            XCTFail("撤销后不能接受旧回复")
        } catch is CancellationError {}
        XCTAssertTrue(cancelled)
    }
}

extension OrganizationCloudTests {
    func testStalePreferenceEditCannotReenableAnOldGrant() throws {
        let settings = try configured()
        try settings.enableOrganization()
        let stale = CloudSettings(storage: storage)
        try settings.disableOrganization()
        XCTAssertThrowsError(try stale.setSupplementsEnabled(false))
        XCTAssertNil(CloudSettings(storage: storage).organizationAuthorization)
    }

    func testFailedRevocationDoesNotBlockTheOtherGrant() async throws {
        let settings = try configured { _ in try Self.response(Self.summary) }
        try settings.enable()
        let grant = try settings.enableOrganization()
        storage.canSave = false
        XCTAssertThrowsError(try settings.disable())
        let result = try await settings.sendOrganization(sample(settings), authorization: grant) { true }
        XCTAssertEqual(result.items.map(\.title), ["测量"])
    }

    func testRepeatingFooterCannotServeAsUnsentBodyOrAValidSupplement() async throws {
        let settings = try configured { request in
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertFalse(body.contains("RUNNING"))
            XCTAssertFalse(body.contains("First sentence.") && body.contains("Second sentence."))
            return try Self.response(Self.summary)
        }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: ["2.1 One\nFirst sentence.\nRUNNING", "2.2 Two\nSecond sentence.\nRUNNING"])
        var cards = ChapterCards()
        for (i, quote) in ["First sentence.", "Second sentence."].enumerated() {
            _ = try cards.upsert(text(quote, in: book, page: i), action: .mark(.green))
        }
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        _ = try await settings.sendOrganization(evidence, authorization: grant) { true }
    }

    func testRepeatedMarkedTextDoesNotProduceSupplementInAnotherSection() async throws {
        let settings = try configured { request in
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertEqual(body.components(separatedBy: "Already marked.").count, 2)
            return try Self.response(Self.summary)
        }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: ["2.1 One\nAlready marked.\n2.2 Two\nAlready marked.\nMore content."])
        var cards = ChapterCards()
        _ = try cards.upsert(text("Already marked.", in: book), action: .mark(.pink))
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        _ = try await settings.sendOrganization(evidence, authorization: grant) { true }
    }

    func testMixedInvalidShapesCannotDiscardAnIndependentValidItem() async throws {
        let settings = try configured { _ in
            try Self.response(#"""
            {"items":[{"kind":"summary","title":"测量","summary":"标记了阈值。","sources":[1]},
                      {"kind":"supplement","title":"捏造","summary":"无效来源。","page":37}]}
            """#)
        }
        let grant = try settings.enableOrganization()
        let result = try await settings.sendOrganization(sample(settings), authorization: grant) { true }
        XCTAssertEqual(result.items.map(\.title), ["测量"])
        XCTAssertTrue(result.partial)
    }
}

extension OrganizationCloudTests {
    func testCrossSectionSummaryCannotUseTwoCorrectButUnrelatedIDs() async throws {
        let settings = try configured { _ in
            try Self.response(#"{"items":[{"kind":"summary","title":"错配","summary":"本条混用了两节。","sources":[1,2]}]}"#)
        }
        let grant = try settings.enableOrganization()
        try settings.setSupplementsEnabled(false)
        let book = try makeBook(lines: ["2.1 One\nFirst.\n2.2 Two\nSecond.\nOther statement."])
        var cards = ChapterCards()
        for quote in ["First.", "Second."] {
            _ = try cards.upsert(text(quote, in: book), action: .mark(.yellow))
        }
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        do {
            _ = try await settings.sendOrganization(evidence, authorization: grant) { true }
            XCTFail("不能把不同小节的来源合并挂到第一节")
        } catch { XCTAssertEqual(error as? CloudError, .invalidResponse) }
    }

    func testUncoveredCardMakesOtherwiseValidSummaryPartial() async throws {
        let settings = try configured { _ in try Self.response(Self.summary) }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: ["First.\nSecond.\nOther statement."])
        var cards = ChapterCards()
        for quote in ["First.", "Second."] {
            _ = try cards.upsert(text(quote, in: book), action: .mark(.yellow))
        }
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
        XCTAssertTrue(result.partial)
    }

    func testPrintingPathWithinHeadingNeverSendsTheLocalPath() async throws {
        let settings = try configured { request in
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertFalse(body.contains("PRIVATE-NAME"))
            return try Self.response(Self.summary)
        }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: ["2.1 One\nFirst.\n2.2 来源：/Users/test/PRIVATE-NAME.pdf\nSecond.\nOther statement."])
        var cards = ChapterCards()
        _ = try cards.upsert(text("First.", in: book), action: .mark(.yellow))
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        _ = try await settings.sendOrganization(evidence, authorization: grant) { true }
    }
}

extension OrganizationCloudTests {
    func testEmbeddedPathsStayOutOfDecodedMaterialsAndOrdinarySlashTitleSurvives() async throws {
        let settings = try configured { request in
            let json = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            let messages = try XCTUnwrap(json?["messages"] as? [[String: String]])
            let user = try XCTUnwrap(messages.last?["content"])
            let input = try JSONSerialization.jsonObject(with: Data(user.utf8)) as? [String: Any]
            XCTAssertEqual(input?["title"] as? String, "TCP/IP")
            let sources = try XCTUnwrap(input?["sources"] as? [[String: Any]])
            XCTAssertEqual(sources.compactMap { $0["text"] as? String }, ["Alpha."])
            XCTAssertNil(input?["author"])
            XCTAssertNil(input?["chapter"])
            return try Self.response(Self.summary)
        }
        let grant = try settings.enableOrganization()
        var book = try makeBook(lines: ["Alpha.\nMore content."], author: "file=/tmp/PRIVATE-AUTHOR.txt")
        book.title = "TCP/IP"
        book.chapters = [.init(title: "folder=/tmp/PRIVATE-CHAPTER", pages: 0..<1)]
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Alpha.", in: book), action: .mark(.pink))
        cards.update(mark) {
            $0.note = "path=/Users/test/PRIVATE.pdf"
            $0.attachments = [copy(in: book, page: 0, recognition: "文件/Users/test/PRIVATE-INK.pdf")]
        }
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        _ = try await settings.sendOrganization(evidence, authorization: grant) { true }
    }

    func testRevokingSameGrantMergesOtherSessionsSupplementPreference() throws {
        let first = try configured()
        let chat = try first.enable()
        try first.enableOrganization()
        let second = CloudSettings(storage: storage)
        try second.setSupplementsEnabled(false)
        try first.disableOrganization()
        let restored = CloudSettings(storage: storage)
        XCTAssertNil(restored.organizationAuthorization)
        XCTAssertFalse(restored.supplementsEnabled)
        XCTAssertFalse(first.supplementsEnabled)
        XCTAssertFalse(first.needsOrganizationDisableRetry)
        XCTAssertEqual(first.authorization, chat)
        XCTAssertEqual(restored.authorization?.service, chat.service)
    }

    func testRevokingSameGrantAfterConflictStillAllowsRetryAfterWriteFailure() throws {
        let first = try configured()
        try first.enableOrganization()
        let second = CloudSettings(storage: storage)
        try second.setSupplementsEnabled(false)
        storage.canSave = false
        XCTAssertThrowsError(try first.disableOrganization())
        XCTAssertTrue(first.needsOrganizationDisableRetry)
        XCTAssertNil(CloudSettings(storage: storage).organizationAuthorization)
        storage.canSave = true
        try first.disableOrganization()
        XCTAssertFalse(first.needsOrganizationDisableRetry)
        XCTAssertNil(CloudSettings(storage: storage).organizationAuthorization)
        XCTAssertFalse(CloudSettings(storage: storage).supplementsEnabled)
    }

    func testStaleRevocationNeverDisablesAReplacementGrant() throws {
        let first = try configured()
        try first.enableOrganization()
        let second = CloudSettings(storage: storage)
        try second.disableOrganization()
        let replacement = try second.enableOrganization()
        let latest = storage.preferences
        XCTAssertThrowsError(try first.disableOrganization())
        XCTAssertNil(first.organizationAuthorization)
        XCTAssertFalse(first.needsOrganizationDisableRetry)
        XCTAssertEqual(storage.preferences, latest)
        XCTAssertEqual(CloudSettings(storage: storage).organizationAuthorization?.service, replacement.service)
    }

    func testReservedOnlyUnmarkedSectionIsReportedAsPartial() async throws {
        let settings = try configured { _ in try Self.response(Self.summary) }
        let grant = try settings.enableOrganization()
        for (suffix, partial) in [("", true), ("\nMore context.", false)] {
            let book = try makeBook(lines: ["2.1 First\nAlpha.\n2.2 Second\nBeta." + suffix])
            var cards = ChapterCards()
            _ = try cards.upsert(text("Alpha.", in: book), action: .mark(.pink))
            let evidence = try XCTUnwrap(prepare(book, cards, settings))
            let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
            XCTAssertEqual(result.partial, partial)
        }
    }
}

extension OrganizationCloudTests {
    func testRevokingOrganizationPreservesAnotherSessionsChatRevocation() throws {
        let first = try configured()
        try first.enable()
        try first.enableOrganization()
        try CloudSettings(storage: storage).disable()
        try first.disableOrganization()
        for state in [first, CloudSettings(storage: storage)] {
            XCTAssertNil(state.organizationAuthorization)
            XCTAssertNil(state.authorization)
            XCTAssertTrue(state.localOnly)
        }
    }
}

extension OrganizationCloudTests {
    func testPassageUsesShortestCompleteSentenceAtExactWrappedPDFRange() async throws {
        let quotes = ["雨停了。", "纸条上写着：「请在\n九月初三的清晨\n送回这本书。」"]
        let settings = try configured { request in
            let payload = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            let messages = try XCTUnwrap(payload?["messages"] as? [[String: String]])
            let user = try XCTUnwrap(messages.last?["content"])
            let input = try JSONSerialization.jsonObject(with: Data(user.utf8)) as? [String: Any]
            let sources = try XCTUnwrap(input?["sources"] as? [[String: Any]])
            XCTAssertEqual(sources.compactMap { $0["text"] as? String }, quotes)
            return try Self.response(#"""
            {"items":[{"kind":"supplement","title":"天气","summary":"雨停了。","sources":[1]},
                      {"kind":"supplement","title":"日期","summary":"核对纸条的日期。","sources":[2]}]}
            """#)
        }
        let grant = try settings.enableOrganization()
        let book = try makeBook(lines: [
            "2.1 风雨\n雨停了。有人从门缝里\n塞进纸条。\n2.2 纸条\n纸条上写着：「请在\n九月初三的清晨\n送回这本书。」后面还写着\n另一个日期。\n这一行只在本机。"
        ], lineStep: 17)
        let expected = try quotes.map { try text($0, in: book) }
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        for _ in 0..<2 {
            let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
            let result = try await settings.sendOrganization(evidence, authorization: grant) { true }
            let anchors = result.items.flatMap(\.anchors)
            XCTAssertEqual(anchors.map(\.quote), quotes)
            XCTAssertEqual(anchors.map(\.ranges), expected.map(\.ranges))
            XCTAssertEqual(anchors.map(\.rects.count), [1, 3])
            XCTAssertTrue(anchors.allSatisfy(outline.matches))
        }
    }

    func testEnglishPassagesKeepTitlesAndNameInitialsWithoutJoiningOtherSentences() throws {
        let settings = try configured()
        let expected = [
            "Dr.\nLin opened the book.", "It was signed by J. P. Smith.", "Ms. Ngo left.",
            "The shelf is 3.14 metres long.", "The drawer was labelled A.",
            "It was filed by J.\nBrown.", "Mr. Li labelled it \"dry.\"", "Dr. Tan waited."
        ]
        let pages = expected.enumerated().map { index, text in
            "1.\(index + 1) 情景\n" + text + " We left at once.\n余下第\(index + 1)行。"
        }
        let book = try makeBook(lines: pages, lineStep: 17)
        let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
        XCTAssertEqual(evidence.input.sources.map(\.text), expected)
        let anchors = try expected.enumerated().map { try text($0.element, in: book, page: $0.offset) }
        XCTAssertEqual(evidence.references.compactMap(\.anchor).map(\.key), anchors.map(\.key))
    }

    func testFilteredTitleLineCannotStartAnOrphanedNameOrJoinAcrossExcludedText() throws {
        let settings = try configured()
        let page = "第一节 Water capacity\nA calm day.\nSee Dr.\nLin for water capacity.\n"
            + "第二节 记录\nMs.\nNgo read /Users/test/private.pdf\non Monday.\nAnother day. We left.\n保留行。"
        let book = try makeBook(lines: [page], lineStep: 17)
        var cards = ChapterCards()
        _ = try cards.upsert(text("See Dr.", in: book), action: .mark(.green))
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        XCTAssertEqual(evidence.input.sources.filter { $0.kind == "passage" }.map(\.text), ["A calm day.", "Another day."])
    }

    func testPassageContinuationRequiresUninterruptedUnmarkedRows() throws {
        let settings = try configured()
        for barrier in ["", "画线处", "path=/Users/test/SECRET.pdf", "实验手册", "Page 12", "重复页眉"] {
            let middle = barrier.isEmpty ? "" : barrier + "\n"
            let book = try makeBook(lines: [
                "2.1 前言\n目录上的全名是《桥边的\n" + middle + "小书店》。多余内容。\n2.2 结语\n重复页眉\n正文。\n重复页眉\n保留行。"
            ], lineStep: 17)
            var cards = ChapterCards()
            if barrier == "画线处" {
                _ = try cards.upsert(text("画线处", in: book), action: .mark(.green))
            }
            let evidence = try XCTUnwrap(prepare(book, cards, settings))
            let passage = evidence.input.sources.first { $0.kind == "passage" && $0.section == 1 }
            let expected = barrier.isEmpty ? "目录上的全名是《桥边的\n小书店》。" : "目录上的全名是《桥边的"
            XCTAssertEqual(passage?.text, expected, barrier)
        }
    }

    func testPassageNeverJoinsOtherPagesSectionsReservedBodyOrDistantRows() throws {
        let settings = try configured()
        let prefix = "2.1 前言\n这一行"
        for (lines, step, expected) in [
            ([prefix + "\n紧邻下一行。\n2.2 结语\n保留行。"], 17, "这一行\n紧邻下一行。"),
            ([prefix + "\n独立段落。\n2.2 结语\n保留行。"], 40, "这一行"),
            ([prefix + "\n2.2 结语\n另一节。\n保留行。"], 17, "这一行"),
            ([prefix, "另一页。\n2.2 结语\n保留行。"], 17, "这一行"),
            (["第一节 前言\n这一行\n保留行。"], 17, "这一行")
        ] {
            let book = try makeBook(lines: lines, lineStep: step)
            let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
            XCTAssertEqual(evidence.input.sources.first?.text, expected, "\(lines), \(step)")
        }
    }

    func testPassageEndingInsideBudgetDoesNotDependOnNextSentenceLength() throws {
        let settings = try configured()
        let rows = (1...12).map { "第\($0)段" + String(repeating: "字", count: 34) }
        let sentence = (rows + ["到此结束。"]).joined(separator: "\n")
        let page = "第一节 长句\n" + sentence + String(repeating: "余", count: 24) + "\n保留行。"
        let book = try makeBook(lines: [page], lineStep: 17)
        let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
        XCTAssertEqual(evidence.input.sources.first?.text.utf16.count, 464)
        XCTAssertEqual(evidence.references.first?.anchor?.ranges, try text(sentence, in: book).ranges)
    }

    func testPassageCannotExpandPastBudgetToCompleteAnOversizedSentence() throws {
        let settings = try configured()
        let rows = (1...15).map { "第\($0)段" + String(repeating: "字", count: 34) }
        let page = (["第一节 长句"] + rows + ["句尾。", "保留行。"]).joined(separator: "\n")
        let book = try makeBook(lines: [page], lineStep: 17)
        let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
        XCTAssertEqual(evidence.input.sources.map(\.text), [rows[0]])
    }
}

extension OrganizationCloudTests {
    func testTopicMatchesChineseAndEnglishSectionTermsInsteadOfIntroductions() throws {
        let settings = try configured()
        let expected = [
            "夜间温度阈值的作用是防止幼苗遭遇冻害。",
            "蒸腾作用让水分从叶片表面的气孔散失。",
            "A tank's water capacity is determined by its internal volume."
        ]
        let book = try makeBook(lines: [
            "1.1 夜间温度阈值\n傍晚，观察者走进了温室。\n当气温降低时暖风机启动。\n" + expected[0],
            "1.2 叶片蒸腾\n窗边摆着几盆花。\n" + expected[1] + "\n这是一项长期观察。",
            "1.3 Water capacity\nIt started on a Tuesday.\n" + expected[2] + "\nThis line stays here."
        ])
        for _ in 0..<2 {
            let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
            XCTAssertEqual(evidence.input.sources.map(\.text), expected)
            XCTAssertEqual(evidence.input.sources.map(\.section), [1, 2, 3])
            let anchors = try expected.enumerated().map { try text($0.element, in: book, page: $0.offset) }
            XCTAssertEqual(evidence.references.compactMap(\.anchor).map(\.key), anchors.map(\.key))
        }
        try settings.setSupplementsEnabled(false)
        XCTAssertNil(try prepare(book, ChapterCards(), settings))
    }

    func testTopicFollowsVerifiedHeadingAndStaysWithinCurrentSection() throws {
        let settings = try configured()
        let definitions = ["水箱容量由内部尺寸决定。", "水泵流量由叶轮转速决定。"]
        for (index, title) in ["水箱容量", "水泵流量"].enumerated() {
            let book = try makeBook(lines: [
                "1.1 \(title)\n开场白。\n" + definitions.joined(separator: "\n")
                    + "\n1.2 校验\n保留早期句子。\n\(title)的另一种说法在旁边。\n保留尾行。"
            ])
            let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
            XCTAssertEqual(evidence.input.sources.map(\.text), [definitions[index], "保留早期句子。"])
        }
    }

    func testTopicReachesLaterPagesWithoutStartingAtTheTailOfAWrappedSentence() throws {
        let settings = try configured()
        let full = "根据记录，水箱的\n容量由内部体积决定。"
        let pages = ["1.1 水箱容量\n先记录日期。"]
            + (2...6).map { "这是当天第\($0)次观察。" }
            + ["上午多云。" + full + "其他说明。\n1.2 说明\n测试结束。\n尾行保留。"]
        let book = try makeBook(lines: pages, lineStep: 17)
        let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
        XCTAssertEqual(evidence.input.sources.map(\.text), [full, "测试结束。"])
        XCTAssertEqual(evidence.references.first?.anchor?.key, try text(full, in: book, page: 6).key)
    }

    func testTopicSkipsReservedMarkedAndUnrelatedSingleWords() throws {
        let settings = try configured()
        let marked = "Water capacity is marked."
        let pages = ["第一节 Water capacity\nFirst usable sentence.\nWater is clear.\n\(marked)\nWater capacity remains private."]
        let book = try makeBook(lines: pages)
        var cards = ChapterCards()
        _ = try cards.upsert(text(marked, in: book), action: .mark(.green))
        let evidence = try XCTUnwrap(prepare(book, cards, settings))
        XCTAssertEqual(evidence.input.sources.map(\.text), [marked, "First usable sentence."])
    }
}

extension OrganizationCloudTests {
    func testTopicCannotUseAnOrphanedContinuationAfterAFilteredLine() throws {
        let settings = try configured()
        let pages = ["第一节 水箱容量\n原先的观察记录。\n在较低水位时需要\n/Users/test/SECRET.pdf\n水箱容量也应增加。\n下一条记录。\n尾行保留。"]
        let book = try makeBook(lines: pages, lineStep: 17)
        let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
        XCTAssertEqual(evidence.input.sources.map(\.text), ["原先的观察记录。"])
    }
}

extension OrganizationCloudTests {
    func testTopicCandidateAfterAnExcludedRowMustHaveARealSentenceStart() throws {
        let settings = try configured()
        let full = "水箱容量是内部可容纳的水量。"
        for prefix in ["", "开头记录。\n"] {
            let page = "第一节 水箱容量\n" + prefix + "考虑到未标记的\n水箱容量未达标。\n" + full + "\n保留正文。"
            let book = try makeBook(lines: [page], lineStep: 17)
            var cards = ChapterCards()
            _ = try cards.upsert(text("考虑到", in: book), action: .mark(.pink))
            let evidence = try XCTUnwrap(prepare(book, cards, settings))
            XCTAssertEqual(evidence.input.sources.filter { $0.kind == "passage" }.map(\.text), [full])
        }
    }

    func testTopicRequiresPunctuationBeforeClosingMarksOnAnExcludedLine() throws {
        let settings = try configured()
        let definition = "水箱容量是内部可容纳的水量。"
        for (qualifier, expected) in [
            ("不能断言（仅凭水位）", definition),
            ("不能断言“仅凭水位”", definition),
            ("不能断言（仅凭水位不够。）", "水箱容量未达标。")
        ] {
            let page = "第一节 水箱容量\n开场白。\n\(qualifier)\n水箱容量未达标。\n\(definition)\n保留正文。"
            let book = try makeBook(lines: [page], lineStep: 17)
            var cards = ChapterCards()
            _ = try cards.upsert(text("不能断言", in: book), action: .mark(.pink))
            let evidence = try XCTUnwrap(prepare(book, cards, settings))
            XCTAssertEqual(evidence.input.sources.map(\.text), ["不能断言", expected], qualifier)
        }
    }

    func testTopicUsesFirstVerifiableSentenceWhenWrappedAndSingleLineMatchesTie() throws {
        let settings = try configured()
        let wrapped = "We need to know\nwater capacity in winter."
        let single = "Water capacity determines tank volume."
        let page = "第一节 Water capacity\nA clear day.\n\(wrapped)\n\(single)\nThis line stays here."
        for (step, expected) in [(17, wrapped), (40, single)] {
            let book = try makeBook(lines: [page], lineStep: step)
            let evidence = try XCTUnwrap(prepare(book, ChapterCards(), settings))
            XCTAssertEqual(evidence.input.sources.map(\.text), [expected], "lineStep \(step)")
            XCTAssertEqual(evidence.references.first?.anchor?.key, try text(expected, in: book).key)
        }
    }
}
