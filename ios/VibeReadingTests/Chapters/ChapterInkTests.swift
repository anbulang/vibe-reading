import PencilKit
import XCTest
@testable import VibeReading

final class ChapterInkTests: XCTestCase {
    private let page = PageKey(bookID: "sample", index: 4)
    private let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x: 0, y: 0, width: 400, height: 600), rotation: 0)

    private func line(_ y: CGFloat, seed: UInt32 = 37) -> PKStroke {
        let points = [40, 60, 80].map { x in
            PKStrokePoint(location: CGPoint(x: CGFloat(x), y: y), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        return PKStroke(ink: PKInk(.pen, color: .blue),
                        path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 1234567890)),
                        randomSeed: seed)
    }

    private func ink(_ strokes: [PKStroke], revision: UInt64 = 1) -> InkPage {
        InkPage(revision: revision, geometry: geometry, drawingData: PKDrawing(strokes: strokes).dataRepresentation())
    }

    private func collected(_ strokes: [PKStroke]) throws -> ChapterCards {
        let copy = try InkAttachment.copy(from: PKDrawing(strokes: strokes), indices: IndexSet(integersIn: strokes.indices),
                                          page: page, geometry: geometry)
        // 拆章后原卡在别章，副本页未变。
        let anchor = TextAnchor(page: PageKey(bookID: page.bookID, index: 0), ranges: [.init(location: 0, length: 1)],
                                rects: [copy.region], quote: "字", needsReview: false)
        var cards = ChapterCards()
        let id = cards.upsert(anchor, action: .mark(.yellow))
        cards.update(id) { $0.attachments = [copy] }
        return try JSONDecoder().decode(ChapterCards.self, from: JSONEncoder().encode(cards))
    }

    private func lines(_ value: InkCandidate) throws -> [CGFloat] {
        try PKDrawing(data: value.copy.drawingData).strokes.compactMap { $0.path.first?.location.y }
    }

    func testOnlyUncollectedGroupRemains() throws {
        let candidates = try ChapterInk.candidates(page: page, ink: ink([line(50), line(201), line(54), line(210)]),
                                                   cards: collected([line(50), line(54)]), ignored: [])
        XCTAssertEqual(candidates.count, 1)
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(try lines(candidate), [201, 210])
        XCTAssertEqual(candidate.page, page)
        XCTAssertEqual(candidate.copy.page, page)
        XCTAssertEqual(candidate.revision, 1)
        XCTAssertEqual(candidate.strokeIDs.count, 2)
    }

    func testIgnoredGroupStaysHiddenAfterReloadAndOtherGroupEdits() throws {
        let original = try ChapterInk.candidates(page: page, ink: ink([line(50), line(200)]), cards: .init(), ignored: [])
        XCTAssertEqual(original.count, 2)
        let ignored = try XCTUnwrap(original.first { $0.copy.region.contains(CGPoint(x: 60, y: 200)) })
        let current = ink([line(50), line(200), line(56)], revision: 2)
        let result = try ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: [ignored.id])
        XCTAssertEqual(try result.map(lines), [[50, 56]])
        let other = PageKey(bookID: page.bookID, index: 3)
        XCTAssertEqual(try ChapterInk.candidates(page: other, ink: current, cards: collected([line(50)]),
                                                  ignored: [ignored.id]).count, 2)
    }

    func testLegacyIgnoredSingleStrokeStaysHiddenNextToNewWriting() throws {
        let original = try ChapterInk.candidates(page: page, ink: ink([line(200)]), cards: .init(), ignored: [])
        let ignoredID = try XCTUnwrap(original.first?.id)
        let current = ink([line(200), line(206)], revision: 2)
        let result = try ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: [ignoredID])
        XCTAssertEqual(try result.map(lines), [[206]])
    }

    func testLegacyIgnoredGroupStillMatchesAnUnchangedMultiStrokeGroup() throws {
        let current = ink([line(200), line(206)])
        let original = try ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: [])
        let ignoredID = try XCTUnwrap(original.first?.id)
        XCTAssertTrue(try ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: [ignoredID]).isEmpty)
    }

    func testAdjacentWritingAndOverdrawSurviveCollectionAtAnotherScale() throws {
        let drawing = PKDrawing(strokes: [line(50), line(56), line(50, seed: 38)])
            .transformed(using: .init(scaleX: 3, y: 3))
        let scaled = PageGeometry(canvasToPage: .init(scaleX: 1 / 3, y: 1 / 3), crop: geometry.crop, rotation: 0)
        let reloaded = InkPage(revision: 3, geometry: scaled, drawingData: drawing.dataRepresentation())
        let result = try ChapterInk.candidates(page: page, ink: reloaded, cards: collected([line(50)]), ignored: [])
        XCTAssertEqual(try result.map(lines), [[56, 50]])
        let copy = try XCTUnwrap(result.first?.copy)
        XCTAssertEqual(try PKDrawing(data: copy.drawingData).strokes.map(\.randomSeed), [37, 38])
        XCTAssertTrue(copy.region.contains(CGPoint(x: 60, y: 56)))
    }

    func testInvisibleAndOffPageStrokesCannotReturnAfterErasing() throws {
        var erased = line(80)
        erased.mask = .init(rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        let result = try ChapterInk.candidates(page: page, ink: ink([erased, line(701), line(130)]),
                                               cards: .init(), ignored: [])
        XCTAssertEqual(try result.map(lines), [[130]])
        let cards = try collected([line(130)])
        XCTAssertTrue(try ChapterInk.candidates(page: page, ink: ink([]), cards: cards, ignored: []).isEmpty)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(cards.items.first?.attachments.first).drawingData).strokes.count, 1)
    }

    func testRevalidationRejectsDifferentPageRevisionStrokesCollectedOrIgnoredGroup() throws {
        let current = ink([line(60)])
        let value = try XCTUnwrap(ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: []).first)
        XCTAssertNotNil(try ChapterInk.revalidatedCopy(value, page: page, ink: current, cards: .init(), ignored: []))
        let other = PageKey(bookID: "other", index: 4)
        XCTAssertNil(try ChapterInk.revalidatedCopy(value, page: other, ink: current, cards: .init(), ignored: []))
        for changed in [ink([]), ink([line(60), line(65)]), ink([line(60, seed: 42)]), ink([line(60)], revision: 2)] {
            XCTAssertNil(try ChapterInk.revalidatedCopy(value, page: page, ink: changed, cards: .init(), ignored: []))
        }
        XCTAssertNil(try ChapterInk.revalidatedCopy(value, page: page, ink: current, cards: collected([line(60)]), ignored: []))
        XCTAssertNil(try ChapterInk.revalidatedCopy(value, page: page, ink: current, cards: .init(), ignored: [value.id]))
    }

    func testPartialErasureInvalidatesPreviewButDoesNotCollectAnOldStrokeAgain() throws {
        var stroke = line(80)
        let old = try XCTUnwrap(ChapterInk.candidates(page: page, ink: ink([stroke]), cards: .init(), ignored: []).first)
        stroke.mask = .init(rect: CGRect(x: 38, y: 77, width: 21, height: 6))
        let partial = ink([stroke])
        XCTAssertNil(try ChapterInk.revalidatedCopy(old, page: page, ink: partial, cards: .init(), ignored: []))
        let updated = try XCTUnwrap(ChapterInk.candidates(page: page, ink: partial, cards: .init(), ignored: []).first)
        XCTAssertLessThan(updated.copy.region.maxX, 61)
        XCTAssertTrue(try ChapterInk.candidates(page: page, ink: partial, cards: collected([line(80)]), ignored: []).isEmpty)
    }

    @MainActor
    func testRecognitionUsesOnlySelectedCopyAndKeepsInkOnFailure() async throws {
        let suggestions = try ChapterInk.candidates(page: page, ink: ink([line(55), line(115)]), cards: .init(), ignored: [])
        let value = try XCTUnwrap(suggestions.first)
        let text = try await InkRecognition.recognize(value.copy) { image in
            // 若两组都进入图像，整体会是竖图。
            image.width > 2 * image.height ? ["  一  ", " ", "二"] : ["邻组混入"]
        }
        XCTAssertEqual(text, "一\n二")
        let missing = try await InkRecognition.recognize(value.copy) { _ in throw CocoaError(.fileReadUnknown) }
        XCTAssertNil(missing)
        XCTAssertEqual(try lines(value), [55])
    }

    func testLegacyCopyAndConfirmedTextRoundTrip() throws {
        var copy = try XCTUnwrap(collected([line(42)]).items.first?.attachments.first)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(copy)) as? [String: Any])
        legacy.removeValue(forKey: "recognizedText")
        let decoded = try JSONDecoder().decode(InkAttachment.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(decoded.recognizedText)
        copy.recognizedText = "校对后的文字"
        let saved = try JSONDecoder().decode(InkAttachment.self, from: JSONEncoder().encode(copy))
        XCTAssertEqual(saved.recognizedText, "校对后的文字")
        XCTAssertEqual(saved.drawingData, decoded.drawingData)
    }

    func testDistantNoteInsideDiagonalBoundsHasItsOwnCopy() throws {
        var diagonal = line(40)
        diagonal.transform = .init(a: 4, b: 4, c: 0, d: 1, tx: -120, ty: -160)
        let current = ink([diagonal, line(190), line(60)])
        let candidates = try ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: [])
        XCTAssertEqual(candidates.count, 2)
        // 斜线从 (40,40) 到 (200,200)，穿过 y=60 的字，与 y=190 的字相距甚远。
        let note = try XCTUnwrap(candidates.first { $0.copy.region.width < 55 })
        XCTAssertEqual(try lines(note), [190])
        let kept = try ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: [note.id])
        XCTAssertEqual(try kept.map(lines), [[40, 60]])
    }

    func testErasedOutsideTailAllowsVisiblePartButKeepsLassoRule() throws {
        var crossing = line(80)
        crossing.transform = .init(a: 1.75, b: 0, c: 0, d: 1, tx: -80, ty: 0)
        XCTAssertTrue(try ChapterInk.candidates(page: page, ink: ink([crossing]), cards: .init(), ignored: []).isEmpty)
        // 原始笔迹跨越页边 x=-10...60，只保留 x=20...60。
        crossing.mask = .init(rect: CGRect(x: 57.25, y: 76, width: 24, height: 8))
        let drawing = PKDrawing(strokes: [crossing])
        XCTAssertThrowsError(try InkAttachment.copy(from: drawing, indices: [0], page: page, geometry: geometry))
        let current = ink([crossing])
        let result = try ChapterInk.candidates(page: page, ink: current, cards: .init(), ignored: [])
        let candidate = try XCTUnwrap(result.first)
        let copy = try XCTUnwrap(ChapterInk.revalidatedCopy(candidate, page: page, ink: current, cards: .init(), ignored: []))
        XCTAssertTrue(copy.region.contains(CGPoint(x: 40, y: 80)))
        XCTAssertGreaterThan(copy.region.minX, 16)
        let saved = try XCTUnwrap(PKDrawing(data: copy.drawingData).strokes.first)
        XCTAssertNotNil(saved.mask)
        XCTAssertEqual(saved.path.first?.location.applying(saved.transform).x, -10)
    }
}
