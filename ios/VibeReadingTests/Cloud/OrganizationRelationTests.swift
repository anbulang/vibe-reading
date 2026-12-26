import XCTest
@testable import VibeReading

@MainActor
final class OrganizationRelationTests: CloudPDFTestCase {
    private let lines = ["2.1 Start\nAlpha. Delta.\n2.2 End\nBeta.\n2.3 More\nGamma.\nReserve sentence."]
    private let summaries = """
        [{"kind":"summary","title":"甲","summary":"读者关注甲。","sources":[1]},
         {"kind":"summary","title":"乙","summary":"读者关注乙。","sources":[2]}]
        """
    private let support = #"{"from":1,"to":2,"kind":"support","reason":"甲说明了乙的依据。"}"#

    private func sample(in book: Book, extra: Bool = false) throws -> (OrganizationEvidence, UUID, UUID) {
        var cards = ChapterCards()
        let first = try cards.upsert(text("Alpha.", in: book), action: .mark(.yellow))
        let second = try cards.upsert(text("Beta.", in: book), action: .mark(.green))
        if extra {
            _ = try cards.upsert(text("Delta.", in: book), action: .mark(.green))
            cards.update(second) { $0.note = "我的疑问" }
        }
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let evidence = try XCTUnwrap(OrganizationEvidence.make(
            outline: outline, materials: .make(outline: outline, cards: cards), cards: cards,
            supplements: extra, service: .init(root: "https://books.invalid", credentialID: UUID())
        ))
        return (evidence, first, second)
    }

    private func answer(_ evidence: OrganizationEvidence, items: String? = nil,
                        relations: String? = nil) throws -> OrganizationCloud.Result {
        let field = relations.map { ",\"relations\":\($0)" } ?? ""
        let message = ["role": "assistant", "content": "{\"items\":\(items ?? summaries)\(field)}"]
        let data = try JSONSerialization.data(withJSONObject: [
            "choices": [["finish_reason": "stop", "message": message]]
        ])
        return try OrganizationCloud.answer(data: data, status: 200, evidence: evidence)
    }

    func testSummaryAndRelationShareSource() throws {
        let book = try makeBook(lines: lines)
        let (evidence, first, second) = try sample(in: book)
        XCTAssertEqual(evidence.input.sources.map(\.text), ["Alpha.", "Beta."])
        let result = try answer(evidence, relations: "[\(support)]")
        XCTAssertEqual(result.items.count, 2)
        XCTAssertEqual(result.items.map(\.cardIDs), [[first], [second]])
        XCTAssertFalse(result.partial)
        XCTAssertEqual(result.relations.count, 1)
        let relation = try XCTUnwrap(result.relations.first)
        XCTAssertEqual(relation.kind, .support)
        XCTAssertEqual(relation.reason, "甲说明了乙的依据。")
        XCTAssertEqual(relation.from.cardID, first)
        XCTAssertEqual(relation.to.cardID, second)
        XCTAssertEqual(relation.from.anchor, try text("Alpha.", in: book))
        XCTAssertEqual(relation.to.anchor, try text("Beta.", in: book))
        XCTAssertEqual(relation.from.sectionID, result.items.first?.sectionID)
        XCTAssertEqual(relation.to.sectionID, result.items.last?.sectionID)
        XCTAssertTrue(relation.references(evidence.materials))
    }

    func testCrossSectionSummaryCannotConsumeAValidRelation() throws {
        let (evidence, _, _) = try sample(in: makeBook(lines: lines))
        let mixed = #"[{"kind":"summary","title":"两节","summary":"混在一起。","sources":[1,2]}]"#
        let result = try answer(evidence, items: mixed, relations: "[\(support)]")
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.relations.count, 1)
        XCTAssertTrue(result.partial)
        XCTAssertThrowsError(try answer(evidence, items: mixed))
    }

    func testReasonUsesUTF16LimitAndRejectedReverseDoesNotMaskValidContrast() throws {
        let (evidence, first, second) = try sample(in: makeBook(lines: lines))
        let reason = String(repeating: "甲", count: 238) + "🌊"
        let result = try answer(evidence, relations: """
        [{"from":2,"to":1,"kind":"contrast","reason":"\(reason)乙"},
         {"from":1,"to":2,"kind":"contrast","reason":"\(reason)"},
         {"from":2,"to":1,"kind":"contrast","reason":"相反顺序仍是同一条关系。"}]
        """)
        XCTAssertEqual(result.relations.map(\.reason), [reason])
        XCTAssertEqual(result.relations.first?.from.cardID, first)
        XCTAssertEqual(result.relations.first?.to.cardID, second)
        XCTAssertTrue(result.partial)
    }

    func testOnlyContrastIgnoresDirectionWhenDeduplicating() throws {
        let (evidence, first, second) = try sample(in: makeBook(lines: lines))
        let result = try answer(evidence, relations: """
        [\(support),
         {"from":1,"to":2,"kind":"support","reason":"理由改写。"},
         {"from":2,"to":1,"kind":"support","reason":"乙也能支持甲。"},
         {"from":2,"to":1,"kind":"contrast","reason":"乙与甲对比。"},
         {"from":1,"to":2,"kind":"contrast","reason":"甲与乙对比。"},
         {"from":1,"to":2,"kind":"prerequisite","reason":"先有甲再有乙。"},
         {"from":1,"to":2,"kind":"example","reason":"甲用来说明乙。"}]
        """)
        XCTAssertEqual(result.relations.map(\.kind), [.support, .support, .contrast, .prerequisite, .example])
        XCTAssertEqual(result.relations.map(\.from.cardID), [first, second, second, first, first])
        XCTAssertEqual(result.relations.first?.reason, "甲说明了乙的依据。")
        XCTAssertTrue(result.partial)
    }

    func testOnlySentMarksFromDistinctSectionsCanConnectAndOneMarkCanBranch() throws {
        let (evidence, first, second) = try sample(in: makeBook(lines: lines), extra: true)
        XCTAssertEqual(evidence.input.sources.map(\.kind), ["mark", "mark", "mark", "note", "passage"])
        let result = try answer(evidence, relations: """
        [{"from":1,"to":1,"kind":"support","reason":"同卡。"},
         {"from":1,"to":2,"kind":"support","reason":"同节。"},
         {"from":4,"to":1,"kind":"support","reason":"备注。"},
         {"from":1,"to":5,"kind":"support","reason":"补充。"},
         {"from":0,"to":3,"kind":"support","reason":"越界。"},
         {"from":1,"to":99,"kind":"support","reason":"虚构。","page":1},
         {"from":3,"to":1,"kind":"support","reason":"乙支持甲。"},
         {"from":3,"to":2,"kind":"support","reason":"乙支持丁。"}]
        """)
        XCTAssertEqual(result.relations.map(\.from.cardID), [second, second])
        XCTAssertEqual(result.relations.map(\.to.anchor.quote), ["Alpha.", "Delta."])
        XCTAssertEqual(result.relations.first?.to.cardID, first)
        XCTAssertTrue(result.partial)
    }

    func testLegacyOrMalformedRelationsPreserveSummariesAndValidSiblings() throws {
        let (evidence, _, _) = try sample(in: makeBook(lines: lines))
        let legacy = try answer(evidence)
        XCTAssertEqual(legacy.items.count, 2)
        XCTAssertTrue(legacy.relations.isEmpty)
        XCTAssertFalse(legacy.partial)
        let malformed = try answer(evidence, relations: "{}")
        XCTAssertEqual(malformed.items.count, 2)
        XCTAssertTrue(malformed.relations.isEmpty)
        XCTAssertTrue(malformed.partial)
        let result = try answer(evidence, relations: """
        [null,1,{"from":1,"to":"2","kind":"support","reason":"错参。"},
         {"from":1,"to":2,"kind":"fake","reason":"不存在。"},
         {"from":1,"to":2,"kind":"example","reason":"  "},
         {"from":1,"to":2,"kind":"support","reason":"[1]"},
         {"from":1,"to":2,"kind":"contrast","reason":"\(String(repeating: "甲", count: 801))"},
         \(support),{}]
        """)
        XCTAssertEqual(result.items.count, 2)
        XCTAssertEqual(result.relations.map(\.reason), ["甲说明了乙的依据。"])
        XCTAssertTrue(result.partial)
    }

    func testRejectedEntriesDoNotCrowdOutLaterEvidence() throws {
        let (evidence, _, _) = try sample(in: makeBook(lines: lines))
        let bad = String(repeating: "null,", count: 64)
        let result = try answer(evidence, relations: "[\(bad)\(support)]")
        XCTAssertEqual(result.relations.map(\.kind), [.support])
        XCTAssertTrue(result.partial)
    }

    func testBothEndpointsMustMatchCardSectionChapterAndBook() throws {
        let (evidence, _, _) = try sample(in: makeBook(lines: lines))
        let relation = try XCTUnwrap(answer(evidence, relations: "[\(support)]").relations.first)
        let index = evidence.materials
        for start in [true, false] {
            let endpoint = start ? relation.from : relation.to
            let other = start ? relation.to : relation.from
            var foreign = endpoint.anchor, outside = endpoint.anchor, uncertain = endpoint.anchor, invalid = endpoint.anchor
            foreign.page = .init(bookID: "another", index: 0)
            outside.page = .init(bookID: index.bookID, index: index.pages.upperBound)
            uncertain.needsReview = true
            invalid.ranges = []
            var bad = [foreign, outside, uncertain, invalid, other.anchor].map {
                OrganizationRelation.Endpoint(cardID: endpoint.cardID, sectionID: endpoint.sectionID, anchor: $0)
            }
            bad.append(.init(cardID: UUID(), sectionID: endpoint.sectionID, anchor: endpoint.anchor))
            bad.append(.init(cardID: endpoint.cardID, sectionID: other.sectionID, anchor: endpoint.anchor))
            for value in bad {
                let changed = OrganizationRelation(kind: .support, reason: relation.reason,
                                                   from: start ? value : other, to: start ? other : value)
                XCTAssertFalse(changed.references(index))
            }
        }
    }

    private func temporaryBook(_ library: BookLibrary) async throws -> Book {
        let imported = try await library.importPDF(from: makeBook(lines: lines).url)
        var draft = ChapterDraft(book: imported)
        try draft.apply(.update(title: "实验", firstPage: 1), at: 0)
        return try await library.saveChapters(draft, for: imported)
    }

    func testMismatchedOrDuplicateRelationsCannotFinishOrBeWritten() async throws {
        let library = BookLibrary(root: folder.appending(path: "library"))
        let book = try await temporaryBook(library)
        let (evidence, _, _) = try sample(in: book)
        let origin = try await library.organizationArchive(for: book.id).origin
        let (running, attempt) = try await library.beginOrganization(
            for: book, origin: origin, materials: evidence.materials, version: "A",
            automatic: false, send: true, makeRecent: true
        )
        let task = try XCTUnwrap(attempt)
        let result = try answer(evidence, relations: "[\(support)]")
        let relation = try XCTUnwrap(result.relations.first)
        let wrongCard = OrganizationRelation.Endpoint(cardID: UUID(), sectionID: relation.from.sectionID,
                                                      anchor: relation.from.anchor)
        let wrong = OrganizationRelation(kind: .example, reason: "来源已失效。", from: wrongCard, to: relation.to)
        for invalid in [[wrong], [relation, relation]] {
            var badResult = result
            badResult.relations = invalid
            do {
                _ = try await library.finishOrganization(for: book, origin: origin, attempt: task, result: badResult)
                XCTFail("不应将无效关系写入当前整理")
            } catch OrganizationStoreError.outdated { }
            var contents = running.contents
            contents.records[0].latest.relations = invalid
            do {
                try await library.saveOrganization(.init(origin: running.origin, contents: contents), for: book)
                XCTFail("存档还需独立检查关系")
            } catch LibraryError.damaged { }
        }
        let reloaded = try await library.organizationArchive(for: book.id)
        XCTAssertEqual(reloaded, running)
    }

    func testJobRoundTripReplacesRelationsAndReadsOldEditionWithoutRelations() async throws {
        let library = BookLibrary(root: folder.appending(path: "library"))
        let book = try await temporaryBook(library)
        let (evidence, _, _) = try sample(in: book)
        let origin = try await library.organizationArchive(for: book.id).origin
        let result = try answer(evidence, relations: "[\(support)]")
        for next in [result, try answer(evidence)] {
            let (_, attempt) = try await library.beginOrganization(
                for: book, origin: origin, materials: evidence.materials, version: "A",
                automatic: false, send: true, makeRecent: true
            )
            _ = try await library.finishOrganization(for: book, origin: origin, attempt: XCTUnwrap(attempt), result: next)
        }
        let restored = try await BookLibrary(root: library.root).organizationArchive(for: book.id)
        let record = try XCTUnwrap(restored.records.first)
        XCTAssertTrue(record.latest.relations.isEmpty)
        XCTAssertEqual(record.previous?.relations, result.relations)
        let data = try JSONEncoder().encode(XCTUnwrap(record.previous))
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(old.removeValue(forKey: "relations"))
        let legacy = try JSONDecoder().decode(OrganizationArchive.Edition.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertTrue(legacy.relations.isEmpty)
        XCTAssertEqual(legacy.items, result.items)
    }

    func testRelationContractAddsNoFieldsToSentMaterials() throws {
        let (evidence, _, _) = try sample(in: makeBook(lines: lines))
        let request = try OrganizationCloud.request(evidence, model: "one", key: "synthetic")
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
        let messages = try XCTUnwrap(body?["messages"] as? [[String: String]])
        XCTAssertEqual(messages.compactMap { $0["role"] }, ["system", "user"])
        let prompt = try XCTUnwrap(messages.first?["content"])
        for field in ["relations", "from", "to", "kind", "reason", "support", "contrast", "prerequisite", "example"] {
            XCTAssertTrue(prompt.contains(field), field)
        }
        let content = try XCTUnwrap(messages.last?["content"])
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        XCTAssertEqual(Set(input.keys), ["title", "author", "chapter", "sections", "sources", "supplements"])
        let sources = try XCTUnwrap(input["sources"] as? [[String: Any]])
        XCTAssertEqual(sources.compactMap { $0["text"] as? String }, ["Alpha.", "Beta."])
        for source in sources {
            XCTAssertEqual(Set(source.keys), ["id", "section", "card", "kind", "text"])
        }
    }
}

extension OrganizationRelationTests {
    func testContrastKeyNormalizesBothManualOrdersAndReadsLegacyManualEntry() throws {
        let a = UUID(), b = UUID()
        typealias Key = OrganizationRelation.Key
        XCTAssertEqual(Key(kind: .contrast, from: a, to: b), Key(kind: .contrast, from: b, to: a))
        XCTAssertNotEqual(Key(kind: .support, from: a, to: b), Key(kind: .support, from: b, to: a))
        let data = try JSONSerialization.data(withJSONObject: [
            "manual": ["_0": "contrast", "from": b.uuidString, "to": a.uuidString]
        ])
        let previous = try JSONDecoder().decode(ChapterMapEdits.RelationEdit.self, from: data)
        XCTAssertEqual(previous, .manual(.contrast, from: b, to: a))
        XCTAssertEqual(previous.key, Key(kind: .contrast, from: a, to: b))
    }
}
