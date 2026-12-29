import SwiftUI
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

    func testSpokenSourcesFollowTheClueEvenWhenAnExcerptHasInkAndAQuestion() throws {
        let passage = "Alpha beta gamma delta epsilon zeta secret."
        let book = try makeBook(lines: ["2.1 First\n" + passage + " Alpha."])
        var cards = ChapterCards()
        let id = try cards.upsert(text(passage, in: book), action: .mark(.green))
        let other = try cards.upsert(text("Alpha", in: book, options: .backwards), action: .mark(.green))
        let rect = CGRect(x: 1, y: 1, width: 12, height: 12)
        cards.update(id) {
            $0.attachments = [InkAttachment(page: $0.source.page, region: rect,
                geometry: .init(canvasToPage: .identity, crop: rect, rotation: 0),
                drawingData: Data([1]), recognizedText: "隐藏识别")]
            $0.note = "隐藏备注"
            $0.customTitle = "隐藏的标题"
            $0.conversation.append(.reader, text: "隐藏旧问", quote: passage)
            $0.conversation.append(.reader, text: "为什么\n写出来", quote: passage)
            $0.conversation.append(.assistant, text: "隐藏答案", quote: passage)
            $0.conversation.draft = "隐藏草稿"
        }
        cards.update(other) { $0.customTitle = "为什么 写出来" }

        let guide = try makeGuide(book, cards: cards)
        let prompt = try XCTUnwrap(guide.cardClue(id))
        XCTAssertEqual(prompt.source, .question)
        XCTAssertEqual(prompt.page, 1)
        XCTAssertEqual(prompt.text, "为什么 写出来")
        XCTAssertEqual(prompt.spoken, guide.spokenClue(id))
        XCTAssertEqual(guide.cardClue(other)?.source, .excerptTitle)
        XCTAssertEqual(guide.clue(id), "为什么 写出来")
        XCTAssertEqual(guide.clue(other), "为什么 写出来")
        XCTAssertTrue(guide.spokenClue(id).contains("我的提问"), guide.spokenClue(id))
        XCTAssertTrue(guide.spokenClue(other).contains("我的标题"), guide.spokenClue(other))
        XCTAssertTrue(guide.spokenClue(id).contains("本页第 1 处"))
        XCTAssertTrue(guide.spokenClue(other).contains("本页第 2 处"))
        for word in ["隐藏", "Alpha", "secret"] {
            XCTAssertFalse(guide.spokenClue(id).contains(word))
        }
    }

    func testExcerptWithInkFromAnotherPageKeepsSourcePositionAndPriority() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nThe answer is 42."])
        var cards = ChapterCards()
        let first = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let id = try cards.upsert(text("The answer is 42.", in: book, page: 1), action: .mark(.green))
        let rect = CGRect(x: 1, y: 1, width: 12, height: 12)
        cards.update(id) {
            $0.attachments = [InkAttachment(page: .init(bookID: book.id, index: 0), region: rect,
                geometry: .init(canvasToPage: .identity, crop: rect, rotation: 0),
                drawingData: Data([1]), recognizedText: "隐藏识别")]
        }
        let unnamed = try makeGuide(book, cards: cards)
        XCTAssertEqual(unnamed.cardClue(id)?.source, .excerpt)
        XCTAssertEqual(unnamed.clue(id), "The answer…")
        XCTAssertEqual(unnamed.candidates, [id, first])

        cards.update(id) { $0.customTitle = "发现盲点" }
        let guide = try makeGuide(book, cards: cards, relations: [.manual(.support, from: id, to: first)])
        let clue = try XCTUnwrap(guide.cardClue(id))
        XCTAssertEqual(guide.candidates, [id, first])
        XCTAssertEqual(clue.source, .excerptTitle)
        XCTAssertEqual(clue.page, 2)
        XCTAssertTrue(clue.spoken.hasPrefix("第 2 页"))
        XCTAssertTrue(clue.spoken.contains("摘录 · 我的标题 · 发现盲点"))
        let link = try XCTUnwrap(ChapterMapScene(map: guide.map).layout.relations.first)
        let spoken = guide.review.relationLabel(link, guide: guide)
        XCTAssertTrue(spoken.contains(clue.spoken))
        XCTAssertFalse(spoken.contains("隐藏"))
        XCTAssertFalse(spoken.contains("42"))
    }

    #if os(iOS)
    // 比较同次离屏渲染，免维护字体或系统图标的固定截图。
    func testDistantCardsKeepSourcesAndSelectionWithoutTextOrAttachmentCounts() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let a = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let b = try cards.upsert(text("Beta", in: book, page: 1), action: .mark(.green))
        let rect = CGRect(x: 1, y: 1, width: 12, height: 12)
        cards.update(b) {
            $0.attachments = [InkAttachment(page: $0.source.page, region: rect,
                geometry: .init(canvasToPage: .identity, crop: rect, rotation: 0), drawingData: Data([1]))]
        }
        let guide = try makeGuide(book, cards: cards)
        let size = try XCTUnwrap(ChapterMapScene(map: guide.map).layout.frames[.card(a)]).size
        func pixels(_ face: some View) throws -> Data {
            let renderer = ImageRenderer(content: face.frame(width: size.width, height: size.height))
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        for scheme in [ColorScheme.light, .dark] {
            let split = ChapterMapStyle(guided: true, scheme: scheme)
            let full = ChapterMapStyle(guided: false, scheme: scheme)
            for scale: CGFloat in [0.139, 0.279, 0.28] {
                let level = ChapterMapPresentation(scale: scale)
                func card(_ id: UUID) throws -> Data {
                    let face = ChapterMapCardContent(try XCTUnwrap(guide.map[id]))
                    return try pixels(MapCardFace(content: face, style: full, level: level, headerLabel: ""))
                }
                func clue(_ value: OutputGuide.Clue, selected: Bool = false) throws -> Data {
                    try pixels(MapClueFace(clue: value, style: split, level: level, selected: selected))
                }
                let first = try XCTUnwrap(guide.cardClue(a))
                let second = try XCTUnwrap(guide.cardClue(b))
                XCTAssertEqual(try card(a) == card(b), scale < 0.28)
                XCTAssertEqual(try clue(first) == clue(second), scale < 0.28)
                XCTAssertNotEqual(try clue(first), try clue(first, selected: true))
                let sources: [ChapterMapCardSource] = [.excerpt, .accepted, .question, .handwriting]
                let icons = try sources.map { try clue(.init(source: $0, text: "同文", page: 1, position: "")) }
                XCTAssertEqual(Set(icons).count, 4)
            }
        }
    }
    #endif

    func testShortCluesAndAdoptedAIRevealNeitherRemainderNorAnswer() throws {
        let passage = "Alpha beta gamma delta epsilon zeta secret."
        let book = try makeBook(lines: ["2.1 First\n" + passage, "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let first = try cards.upsert(text(passage, in: book), action: .mark(.green))
        let anchor = try text("Beta", in: book, page: 1)
        let last = cards.upsert(anchor, action: .explain)
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let supplement = OrganizationItem(kind: .supplement, sectionID: try XCTUnwrap(outline.sources.last?.id),
                                          title: "隐藏 AI 标题", summary: "隐藏摘要", anchors: [anchor])
        cards.update(last) {
            $0.acceptedSupplement = supplement
            $0.customTitle = "隐藏的个人标题"
            $0.conversation.append(.reader, text: "隐藏的问题", quote: nil)
        }
        let guide = try makeGuide(book, cards: cards)
        XCTAssertEqual(guide.cardClue(first)?.source, .excerpt)
        XCTAssertEqual(guide.clue(first), "Alpha beta gamma…")
        XCTAssertFalse(guide.spokenClue(first).contains("delta"))
        XCTAssertEqual(guide.candidates, [first])
        let ai = try XCTUnwrap(guide.cardClue(last))
        XCTAssertEqual(ai.source, .accepted)
        XCTAssertEqual(ai.page, 2)
        XCTAssertEqual(ai.text, "AI 补充")
        XCTAssertTrue(ai.spoken.contains("已采纳"))
        XCTAssertFalse(ai.spoken.contains("隐藏"))
        XCTAssertFalse(ai.spoken.contains("Beta"))
        XCTAssertNil(guide.cardClue(UUID()))
    }

    func testShortSentencesStayIncompleteInCardsAndSpokenRelationEndpoints() throws {
        let book = try makeBook(lines: ["2.1 Start\n答案是四十二。", "2.2 End\n水温达到九十度。"])
        var cards = ChapterCards()
        let first = try cards.upsert(text("答案是四十二。", in: book), action: .mark(.yellow))
        let second = try cards.upsert(text("水温达到九十度。", in: book, page: 1), action: .mark(.green))
        cards.update(second) { $0.customTitle = "水温达到九十度。" }
        let guide = try makeGuide(book, cards: cards, relations: [.manual(.support, from: first, to: second)])
        let link = try XCTUnwrap(ChapterMapScene(map: guide.map).layout.relations.first)
        let spoken = guide.review.relationLabel(link, guide: guide)
        XCTAssertTrue(spoken.contains("甲支持乙"))
        for (id, answer) in [(first, "四十二"), (second, "九十度")] {
            let clue = try XCTUnwrap(guide.cardClue(id))
            XCTAssertFalse(clue.text.isEmpty)
            XCTAssertFalse(guide.clue(id).contains(answer), guide.clue(id))
            XCTAssertFalse(guide.spokenClue(id).contains(answer), guide.spokenClue(id))
            XCTAssertFalse(spoken.contains(answer), spoken)
            XCTAssertTrue(spoken.contains(clue.text))
        }
    }

    func testExcerptElisionHidesWordsEvenWithoutAPeriodOrAtTheClueLimit() throws {
        let book = try makeBook(lines: ["答案是四十二", "Alpha beta gamma.", "阈值",
                                        "The answer is 42.", "The answer is 42"])
        var cards = ChapterCards()
        let first = try cards.upsert(text("答案是四十二", in: book), action: .mark(.pink))
        let edge = try cards.upsert(text("Alpha beta gamma.", in: book, page: 1), action: .mark(.blue))
        let word = try cards.upsert(text("阈值", in: book, page: 2), action: .mark(.green))
        let punctuated = try cards.upsert(text("The answer is 42.", in: book, page: 3), action: .mark(.green))
        let exact = try cards.upsert(text("The answer is 42", in: book, page: 4), action: .mark(.green))
        cards.update(edge) { $0.customTitle = "Alpha beta gamma" }
        let guide = try makeGuide(book, cards: cards)
        XCTAssertFalse(guide.clue(first).contains("四十二"), guide.clue(first))
        XCTAssertFalse(guide.clue(edge).contains("gamma"), guide.clue(edge))
        XCTAssertEqual(guide.clue(word), "阈值")
        for id in [punctuated, exact] {
            XCTAssertEqual(guide.clue(id), "The answer…")
            XCTAssertFalse(guide.clue(id).contains("42"), guide.clue(id))
            XCTAssertFalse(guide.spokenClue(id).contains("42"), guide.spokenClue(id))
        }
        cards.update(first) { $0.customTitle = "我会怎样回答？" }
        cards.update(edge) { $0.conversation.append(.reader, text: "三个字母怎样排序？", quote: nil) }
        let changed = try makeGuide(book, cards: cards)
        XCTAssertEqual(changed.clue(first), "我会怎样回答？")
        XCTAssertEqual(changed.clue(edge), "三个字母怎样排序？")
    }

    func testShortChinesePhrasesRetainARecognizableBeginning() throws {
        let long = "下一次换一种方式解决问题试试看。"
        let book = try makeBook(lines: [long, "合书回想"])
        var cards = ChapterCards()
        let first = try cards.upsert(text(long, in: book), action: .mark(.blue))
        let second = try cards.upsert(text("合书回想", in: book, page: 1), action: .mark(.pink))
        let guide = try makeGuide(book, cards: cards)
        XCTAssertTrue(guide.clue(first).hasPrefix("下一次换一种"), guide.clue(first))
        XCTAssertFalse(guide.clue(first).contains("解决"))
        XCTAssertEqual(guide.clue(second), "合书…")
    }

    private func makeGuide(
        _ book: Book, cards: ChapterCards = .init(),
        relations: [ChapterMapEdits.RelationEdit] = [], collapsed: Int? = nil,
        previous: Bool = false, supplements: Bool = false,
        adjust: (inout OrganizationArchive, ChapterMaterials) throws -> Void = { _, _ in }
    ) throws -> OutputGuide {
        let outline = try ChapterOutline.read(book: book, chapter: XCTUnwrap(book.chapters.first))
        let materials = ChapterMaterials.make(outline: outline, cards: cards)
        let origin = try OrganizationArchive.Origin(entryID: UUID(), chapterLoadFailed: false,
            chapterRevision: book.chapterRevision, source: XCTUnwrap(LibrarySourceVersion(book.url)),
            revision: nil, session: UUID())
        var archive = OrganizationArchive(origin: origin, contents: .init(bookID: book.id))
        _ = archive.begin(materials, version: "v1", for: book, automatic: false, send: false)
        if let collapsed { archive.adjust(.init(expanded: false), section: materials.sections[collapsed], in: materials) }
        if !relations.isEmpty {
            try archive.setMapEdits(.init(relations: relations), for: materials.pages)
        }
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

    func testReadCardAfterChangingTheStartingPointCentersTheNewClue() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let first = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let second = try cards.upsert(text("Beta", in: book, page: 1), action: .mark(.green))
        let guide = try makeGuide(book, cards: cards)
        let scene = ChapterMapScene(map: guide.map)
        var view = OutputViewState(cardID: guide.first)
        XCTAssertEqual(view.cardID, first)
        view.cardID = guide.next(after: view.cardID)
        XCTAssertEqual(view.cardID, second)
        var input = ChapterMapInteraction(bounds: scene.layout.bounds, size: .init(width: 280, height: 220))
        input.readable(in: scene, preferredCardID: view.cardID)
        XCTAssertEqual(input.viewport.scale, 1)
        input.begin(at: CGPoint(x: 140, y: 110), in: scene)
        XCTAssertEqual(input.end(in: scene), .select(.node(.card(second))))
    }

    private func denseChapter() throws -> (Book, ChapterCards) {
        let words = (0..<6).map { "word\($0)" }
        let book = try makeBook(lines: (0..<8).map { "3.\($0 + 1) Topic \($0 + 1)\n" + words.joined(separator: " ") })
        var cards = ChapterCards()
        for page in 0..<8 {
            for word in words {
                _ = try cards.upsert(text(word, in: book, page: page), action: .mark(.green))
            }
        }
        return (book, cards)
    }

    func testGuideFoldsSurviveMaterialsRoundTripAtTheSameVisibleCardWithoutEditingTheMap() throws {
        let (book, cards) = try denseChapter()
        let guide = try makeGuide(book, cards: cards)
        XCTAssertEqual(guide.map.sections.count, 8)
        let root = ChapterMap.Node.section(guide.map.sections[0].key)
        let selected = guide.candidates[13]
        let target = ChapterMap.Node.card(selected)
        var folds = OutputGuide.Folds(guide, selected: guide.first)
        folds.temporary[root] = false
        folds.temporary = guide.revealing(selected, in: folds.temporary)
        let before = ChapterMapScene(map: guide.map, temporary: folds.temporary)
        let size = CGSize(width: 280, height: 465)
        var input = ChapterMapInteraction(bounds: before.layout.bounds, size: size)
        input.readable(in: before, preferredCardID: selected)
        let center = input.viewport.outputCenter

        let updated = try makeGuide(book, cards: cards)
        folds.refresh(updated)
        let restored = ChapterMapScene(map: updated.map, temporary: folds.temporary)
        var view = ChapterMapViewport(bounds: restored.layout.bounds, size: size)
        view.focus(on: center, scale: input.viewport.scale)
        let rect = try XCTUnwrap(restored.layout.frames[target])
        XCTAssertEqual(view.screenPoint(.init(x: rect.midX, y: rect.midY)), CGPoint(x: 140, y: 232.5))
        XCTAssertEqual(restored.hit(view.outputCenter), .select(.node(target)))
        XCTAssertEqual(restored.expanded[root], false)
        let material = ChapterMapScene(map: updated.map)
        XCTAssertEqual(material.expanded[root], true)
        XCTAssertNotEqual(material.hit(center), .select(.node(target)))
        let fresh = OutputGuide.Folds(updated, selected: selected)
        XCTAssertEqual(ChapterMapScene(map: updated.map, temporary: fresh.temporary).expanded[root], true)
    }

    func testReopeningAfterTemporaryFoldFollowsCenteredCardAtSavedScale() throws {
        let (book, cards) = try denseChapter()
        let guide = try makeGuide(book, cards: cards)
        let root = ChapterMap.Node.section(guide.map.sections[0].key)
        let folded = ChapterMapScene(map: guide.map, temporary: [root: false])
        let size = CGSize(width: 280, height: 465)
        // 第二组靠近左界，宽窗读卡时受限，切回窄窗才可完全居中。
        for (index, width, scale) in [(13, 280.0, 1.25), (12, 450.0, 1.0)] {
            let selected = guide.candidates[index]
            let fresh = OutputGuide.Folds(guide, selected: selected)
            let reopened = ChapterMapScene(map: guide.map, temporary: fresh.temporary)
            var input = ChapterMapInteraction(bounds: folded.layout.bounds, size: .init(width: width, height: size.height))
            input.readable(in: folded, preferredCardID: selected)
            input.zoom(by: scale)
            var saved = OutputViewState(cardID: selected)
            saved.saveMapPosition(input.viewport, in: folded)
            let decoded = try JSONDecoder().decode(OutputViewState.self, from: JSONEncoder().encode(saved))
            var resumed = ChapterMapInteraction(bounds: reopened.layout.bounds, size: size)
            decoded.restoreMapPosition(&resumed, in: reopened)
            let moved = try XCTUnwrap(reopened.layout.frames[.card(selected)])
            XCTAssertEqual(resumed.viewport.scale, scale)
            XCTAssertEqual(resumed.viewport.screenPoint(.init(x: moved.midX, y: moved.midY)), CGPoint(x: 140, y: 232.5))
            XCTAssertEqual(reopened.hit(resumed.viewport.outputCenter), .select(.node(.card(selected))))
        }
    }

    func testOverviewAndHiddenSelectionKeepTheirPositionWhenSwitchingViews() throws {
        let (book, cards) = try denseChapter()
        let guide = try makeGuide(book, cards: cards)
        let root = ChapterMap.Node.section(guide.map.sections[0].key)
        let visible = ChapterMapScene(map: guide.map)
        let folded = ChapterMapScene(map: guide.map, temporary: [root: false])
        var saved = OutputViewState(cardID: guide.first)
        let overview = ChapterMapViewport(bounds: visible.layout.bounds, size: .init(width: 650, height: 1000))
        saved.saveMapPosition(overview, in: visible)
        let size = CGSize(width: 280, height: 465)
        var resumed = ChapterMapInteraction(bounds: visible.layout.bounds, size: size)
        saved.restoreMapPosition(&resumed, in: visible)
        XCTAssertEqual(resumed.viewport.outputCenter, overview.outputCenter)
        XCTAssertEqual(resumed.viewport.scale, overview.scale)

        var input = ChapterMapInteraction(bounds: folded.layout.bounds, size: size)
        input.readable(in: folded, preferredCardID: guide.candidates[13])
        saved.saveMapPosition(input.viewport, in: folded)
        saved.restoreMapPosition(&resumed, in: visible)
        XCTAssertEqual(resumed.viewport.outputCenter, input.viewport.outputCenter)
    }

    func testReopeningKeepsPannedPositionAndLegacyAbsoluteCenterEvenInsideTheSelectedCard() throws {
        let (book, cards) = try denseChapter()
        let guide = try makeGuide(book, cards: cards)
        let selected = guide.candidates[13]
        let root = ChapterMap.Node.section(guide.map.sections[0].key)
        let folded = ChapterMapScene(map: guide.map, temporary: [root: false])
        let reopened = ChapterMapScene(map: guide.map)
        let size = CGSize(width: 280, height: 465)
        var input = ChapterMapInteraction(bounds: folded.layout.bounds, size: size)
        input.readable(in: folded, preferredCardID: selected)
        let center = input.viewport.outputCenter
        let legacy = OutputViewState(cardID: selected, mapCenter: center, mapScale: 1)
        var resumed = ChapterMapInteraction(bounds: reopened.layout.bounds, size: size)
        legacy.restoreMapPosition(&resumed, in: reopened)
        XCTAssertEqual(resumed.viewport.outputCenter, center)

        input.begin(at: CGPoint(x: 140, y: 230), in: folded)
        input.move(to: CGPoint(x: 140, y: 246), in: folded)
        _ = input.end(in: folded)
        var saved = OutputViewState(cardID: selected)
        saved.saveMapPosition(input.viewport, in: folded)
        saved.restoreMapPosition(&resumed, in: reopened)
        XCTAssertEqual(resumed.viewport.outputCenter, CGPoint(x: center.x, y: center.y - 16))
    }

    func testGuideRevealsOnlyOnFirstSelectionOrChangeAndRespectsMaterialEdits() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha.", "2.2 Last\nBeta."])
        var cards = ChapterCards()
        let first = try cards.upsert(text("Alpha", in: book), action: .mark(.yellow))
        let last = try cards.upsert(text("Beta", in: book, page: 1), action: .mark(.green))
        let guide = try makeGuide(book, cards: cards, collapsed: 0)
        let section = ChapterMap.Node.section(guide.map.sections[0].key)
        let group = ChapterMap.Node.group(try XCTUnwrap(guide.map[first]?.groupID))
        var folds = OutputGuide.Folds(guide, selected: first)
        XCTAssertNotNil(ChapterMapScene(map: guide.map, temporary: folds.temporary).layout.frames[.card(first)])
        folds.temporary[section] = false
        folds.temporary[group] = false
        folds.refresh(guide)
        let returned = ChapterMapScene(map: guide.map, temporary: folds.temporary)
        XCTAssertEqual(returned.expanded[section], false)
        XCTAssertEqual(returned.expanded[group], false)
        folds.temporary = guide.revealing(last, in: folds.temporary)
        XCTAssertNil(ChapterMapScene(map: guide.map, temporary: folds.temporary).layout.frames[.card(first)])
        folds.temporary = guide.revealing(first, in: folds.temporary)
        XCTAssertNotNil(ChapterMapScene(map: guide.map, temporary: folds.temporary).layout.frames[.card(first)])

        let changed = try makeGuide(book, cards: cards, collapsed: 1)
        folds.temporary = guide.revealing(last, in: folds.temporary)
        folds.refresh(changed)
        let edited = ChapterMapScene(map: changed.map, temporary: folds.temporary)
        XCTAssertNil(edited.layout.frames[.card(last)], "完整材料中主动收起的小节优先")
        XCTAssertTrue(changed.map.sections[0].expanded)
        XCTAssertFalse(guide.map.sections[0].expanded)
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

extension OutputGuideTests {
    func testOnlyCollectedInkAndItsOwnTitleCanSupplyTheHandwrittenClue() throws {
        let book = try makeBook(lines: ["2.1 First\nAlpha."])
        let page = PageKey(bookID: book.id, index: 0)
        let rect = CGRect(x: 2, y: 2, width: 20, height: 20)
        let copy = InkAttachment(page: page, region: rect, geometry: .init(canvasToPage: .identity,
            crop: rect, rotation: 0), drawingData: Data([1]), recognizedText: "隐藏识别")
        var cards = ChapterCards()
        let id = UUID()
        cards.insert(.init(id: id, source: .ink(page, rect), note: "隐藏备注", inkCopies: [copy]))
        let unnamed = try XCTUnwrap(makeGuide(book, cards: cards).cardClue(id))
        XCTAssertEqual(unnamed.source, .handwriting)
        XCTAssertEqual(unnamed.text, "我的手绘")
        XCTAssertTrue(unnamed.spoken.contains("已收录"))
        XCTAssertFalse(unnamed.spoken.contains("隐藏"))
        cards.update(id) { $0.customTitle = "检查思路" }
        let named = try XCTUnwrap(makeGuide(book, cards: cards).cardClue(id))
        XCTAssertEqual(named.source, .handwritingTitle)
        XCTAssertEqual(named.text, "检查思路")
        XCTAssertTrue(named.spoken.contains("我的标题"))
        XCTAssertFalse(named.spoken.contains("隐藏"))
    }
}
