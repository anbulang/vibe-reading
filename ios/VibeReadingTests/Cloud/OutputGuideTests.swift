import XCTest
@testable import VibeReading

@MainActor
final class OutputGuideTests: CloudPDFTestCase {
    func testGuidedSpeechSeparatesRepeatedWordsWithoutExposingAnswers() throws {
        let book = try makeBook(lines: ["2.1 Start\nAlpha beta Alpha."])
        var cards = ChapterCards()
        let second = try cards.upsert(text("Alpha", in: book, options: .backwards), action: .mark(.yellow))
        let first = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        for id in [first, second] {
            cards.update(id) {
                $0.conversation.append(.assistant, text: "隐藏答案", quote: nil)
                $0.conversation.draft = "隐藏草稿"
            }
        }
        let guide = try makeGuide(book, cards: cards)
        for (index, id) in [first, second].enumerated() {
            let spoken = guide.spokenClue(id)
            XCTAssertTrue(spoken.hasPrefix("第 1 页 · 本页第 \(index + 1) 处"), spoken)
            XCTAssertTrue(spoken.contains("Alpha"))
            XCTAssertFalse(spoken.contains("隐藏"))
        }
    }

    private func makeGuide(
        _ book: Book, cards: ChapterCards = .init(), previous: Bool = false, supplements: Bool = false,
        adjust: (inout OrganizationArchive, ChapterMaterials) throws -> Void = { _, _ in }
    ) throws -> OutputGuide {
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        _ = archive.begin(materials, version: "v1", for: book, automatic: false, send: false)
        try adjust(&archive, materials)
        let review = OrganizationReview(book: book, archive: archive, pages: materials.pages, previous: previous)
        return OutputGuide(snapshot: .init(review: review, cards: cards, sections: materials.sections,
                           active: true, recordUnavailable: false, outdated: false, suggestionsCurrent: true),
                           supplements: supplements)
    }

    func testPersonalInkBeatsHighlightAndNoAnswerLeaks() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha beta gamma delta epsilon zeta secret.", "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let mark = try cards.upsert(text("Alpha beta gamma delta epsilon zeta secret.", in: book), action: .mark(.yellow))
        let ink = try cards.upsert(text("Beta", in: book, page: 1), action: .mark(.green))
        let rect = CGRect(x: 1, y: 1, width: 12, height: 12)
        cards.update(ink) {
            $0.attachments = [InkAttachment(page: .init(bookID: book.id, index: 1), region: rect,
                geometry: .init(canvasToPage: .identity, crop: rect, rotation: 0),
                drawingData: Data([1]), recognizedText: "识别内容")]
            $0.note = "完整的答案"
            $0.conversation.append(.reader, text: "步长变成 2 呢？", quote: nil)
            $0.conversation.append(.assistant, text: "不可泄露的答案", quote: nil)
            $0.conversation.draft = "未发送"
        }
        let guide = try makeGuide(book, cards: cards)
        XCTAssertEqual(guide.first, ink)
        XCTAssertEqual(guide.next(after: ink), mark)
        XCTAssertFalse(guide.map.canEdit)
        XCTAssertTrue(guide.clue(ink).contains("步长"))
        for word in ["识别内容", "答案", "未发送", "secret"] {
            XCTAssertFalse(guide.clue(ink).contains(word))
            XCTAssertFalse(guide.clue(mark).contains(word))
        }
        let hint = guide.hint(ink)
        XCTAssertTrue(guide.matches(hint))
        cards.update(ink) { $0.note = "修改过" }
        XCTAssertFalse(try makeGuide(book, cards: cards).matches(hint))
        cards.remove(ink)
        let refreshed = try makeGuide(book, cards: cards)
        XCTAssertFalse(refreshed.matches(hint))
        XCTAssertNil(refreshed.restored(ink))
        XCTAssertEqual(refreshed.first, mark)
    }

    func testChapterHintTracksPersonalRelationWithoutInvalidatingCardHint() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha beta."])
        var cards = ChapterCards()
        let a = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let b = try cards.upsert(text("beta", in: book), action: .mark(.green))
        let connected = try makeGuide(book, cards: cards) { archive, materials in
            try archive.setMapEdits(.init(relations: [.manual(.support, from: a, to: b)]), for: materials.pages)
        }
        XCTAssertEqual(connected.map.relations.first?.kind, .support)
        let removed = try makeGuide(book, cards: cards)
        XCTAssertFalse(removed.matches(connected.hint(nil)))
        XCTAssertTrue(removed.matches(connected.hint(a)))
    }

    func testChapterHintTracksSectionAndThemeButIgnoresFoldingAndSessionChanges() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha beta."])
        var cards = ChapterCards()
        let id = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let initial = try makeGuide(book, cards: cards).hint(nil)
        func changed(_ title: String?) throws -> OutputGuide {
            try makeGuide(book, cards: cards) { archive, materials in
                let section = try XCTUnwrap(materials.sections.first)
                archive.adjust(.init(title: title, expanded: false), section: section, in: materials)
            }
        }
        XCTAssertTrue(try changed(nil).matches(initial))
        XCTAssertFalse(try changed("我的小节").matches(initial))
        let regrouped = try makeGuide(book, cards: cards) { archive, materials in
            let key = ChapterMap.SectionKey(source: try XCTUnwrap(materials.sections.first).source)
            let theme = ChapterMap.GroupID(section: key, kind: .theme(UUID()))
            try archive.setMapEdits(.init(groups: [theme: .init(title: "我的主题")], assignments: [id: theme]),
                                    for: materials.pages)
        }
        XCTAssertFalse(regrouped.matches(initial))
        let stored = String(decoding: try JSONEncoder().encode(regrouped.hint(nil)), as: UTF8.self)
        XCTAssertFalse(stored.contains("我的主题"))
        XCTAssertFalse(stored.contains("Alpha"))
    }

    func testChapterHintFollowsVisibleSuggestionsAndStablePersonalCitations() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha beta gamma."])
        var cards = ChapterCards()
        let a = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let b = try cards.upsert(text("beta", in: book), action: .mark(.green))
        for id in [a, b] { cards.update(id) { $0.note = "手记" } }
        let anchor = try text("gamma", in: book)
        let suggestionID = UUID(), summaryID = UUID()
        func guide(_ title: String, visible: Bool, order: [UUID]) throws -> OutputGuide {
            try makeGuide(book, cards: cards, supplements: visible) { archive, materials in
                let section = try XCTUnwrap(materials.sections.first)
                let sources = order.map { OrganizationItem.PersonalSource.note(cardID: $0) }
                let digests = Dictionary(uniqueKeysWithValues: sources.map {
                    (OrganizationItem.Citation.personal($0), OrganizationItem.Citation.digest("手记"))
                })
                let summary = OrganizationItem(id: summaryID, kind: .summary, sectionID: section.id, title: "我的问题",
                    summary: "参考两条手记", cardIDs: [a, b], personalSources: Set(sources), textDigests: digests)
                let suggestion = OrganizationItem(id: suggestionID, kind: .supplement, sectionID: section.id,
                    title: title, summary: "待核对", anchors: [anchor])
                let task = try XCTUnwrap(archive.begin(materials, version: "v1", for: book, automatic: false, send: true))
                XCTAssertTrue(archive.finish(task, items: [summary, suggestion]))
            }
        }
        let shown = try guide("补充甲", visible: true, order: [a, b])
        XCTAssertTrue(shown.map.suggestions.isEmpty)
        XCTAssertTrue(try guide("补充甲", visible: true, order: [b, a]).matches(shown.hint(nil)))
        XCTAssertFalse(try guide("补充乙", visible: true, order: [a, b]).matches(shown.hint(nil)))
        let hidden = try guide("补充甲", visible: false, order: [a, b])
        XCTAssertTrue(try guide("补充乙", visible: false, order: [b, a]).matches(hidden.hint(nil)))
    }

    func testChapterHintDistinguishesPreviousEditionEvenForSameInput() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha beta."])
        func edition(previous: Bool) throws -> OutputGuide {
            try makeGuide(book, previous: previous) { archive, materials in
                for _ in 0..<2 {
                    let task = try XCTUnwrap(archive.begin(materials, version: "v1", for: book, automatic: false, send: true))
                    XCTAssertTrue(archive.finish(task, items: []))
                }
            }
        }
        let latest = try edition(previous: false)
        let previous = try edition(previous: true)
        XCTAssertTrue(previous.matches(previous.hint(nil)))
        XCTAssertFalse(latest.matches(previous.hint(nil)))
        let old = try JSONDecoder().decode(OutputHint.self, from: Data(#"{"version":"v1","time":42}"#.utf8))
        XCTAssertEqual(old.time, 42)
        XCTAssertFalse(latest.matches(old))
        XCTAssertTrue(latest.referenceLabel(previous.hint(nil)).contains("上一版"))
        XCTAssertTrue(latest.referenceLabel(old).contains("无法核对"))
    }

    func testOnlyExplicitlyRequestedMaterialEditionIsRecordedOnceWhenShown() throws {
        let latest = OutputHint(cardID: nil, version: "v2", previous: false)
        let previous = OutputHint(cardID: nil, version: "v1", previous: true)
        var visit = OutputMaterialVisit()
        visit.loaded = latest
        XCTAssertNil(visit.take())
        visit.requestedPrevious = false
        XCTAssertEqual(visit.take(), latest)
        XCTAssertNil(visit.take())
        visit.requestedPrevious = true
        XCTAssertNil(visit.take())
        visit.loaded = nil
        XCTAssertNil(visit.take())
        visit.loaded = previous
        XCTAssertEqual(visit.take(), previous)
        XCTAssertNil(visit.take())
        visit.requestedPrevious = false
        XCTAssertNil(visit.take())
        visit.loaded = latest
        XCTAssertEqual(visit.take(), latest)
    }

    func testNoPersonalCardUsesTopicAndLayoutClamps() throws {
        let guide = try makeGuide(makeBook(lines: ["2.1 First\nAlpha."]))
        XCTAssertNil(guide.first)
        XCTAssertEqual(guide.clue(nil), guide.map.title)
        XCTAssertTrue(guide.matches(guide.hint(nil)))
        XCTAssertEqual(OutputLayout(width: 1000, ratio: 0.45).left, 450, accuracy: 0.1)
        XCTAssertLessThanOrEqual(OutputLayout(width: 1000, ratio: 1).left, 600)
        XCTAssertGreaterThanOrEqual(OutputLayout(width: 900, ratio: -1).left, 280)
        XCTAssertEqual(OutputLayout(width: 500, ratio: 0.4).left, 0)
    }

    func testMapPositionAfterNarrowWindowAndPaperScale() throws {
        let frame = CGRect(x: -400, y: 0, width: 1600, height: 1700)
        var interaction = ChapterMapInteraction(bounds: frame, size: .init(width: 450, height: 500))
        interaction.focus(on: .init(x: 150, y: 750), scale: 1.2)
        let point = interaction.viewport.outputCenter
        interaction.update(bounds: frame, size: .init(width: 330, height: 400))
        XCTAssertEqual(interaction.viewport.outputCenter, point)
        XCTAssertEqual(interaction.viewport.scale, 1.2, accuracy: 0.001)
        let paper = OutputLayout.paperScale(width: 465)
        XCTAssertEqual(147 * paper / OutputLayout.paperScale(width: 465), 147, accuracy: 0.001)
        XCTAssertEqual(2 * paper, OutputLayout.paperScale(width: 930), accuracy: 0.001)
    }

    func testCompletedGuideSupersedesTheSceneBuiltWhileMaterialsWereRefreshing() throws {
        let book = try makeBook(lines: ["2.1 One\nAlpha beta."])
        var cards = ChapterCards()
        let removed = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let first = try makeGuide(book, cards: cards)
        let oldRequest = first.sceneRequest(temporary: [:])
        let firstScene = ChapterMapScene(map: first.map, temporary: oldRequest.temporary)
        let oldRect = try XCTUnwrap(firstScene.layout.frames[.card(removed)])
        let center = CGPoint(x: oldRect.midX, y: oldRect.midY)
        XCTAssertEqual(firstScene.hit(center), .select(.node(.card(removed))))

        // 材料已换版，讲解投影稍后才交付，期间画布可能按旧投影先排好一次。
        cards.remove(removed)
        let added = try cards.upsert(text("beta", in: book), action: .mark(.green))
        let current = try makeGuide(book, cards: cards)
        let request = current.sceneRequest(temporary: [:])
        XCTAssertNotEqual(oldRequest, request)
        XCTAssertEqual(request, current.sceneRequest(temporary: [:]))
        let scene = request == oldRequest ? firstScene : ChapterMapScene(map: current.map, temporary: request.temporary)
        XCTAssertNil(scene.layout.frames[.card(removed)])
        XCTAssertEqual(scene.hit(center), .select(.node(.card(added))))
        let section = ChapterMap.Node.section(try XCTUnwrap(current.map.sections.first).key)
        let folded = current.sceneRequest(temporary: [section: false])
        XCTAssertNotEqual(request, folded)
        XCTAssertNil(ChapterMapScene(map: current.map, temporary: folded.temporary).layout.frames[.card(added)])
    }
}
