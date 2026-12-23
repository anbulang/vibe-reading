import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ReaderJourneyTests: XCTestCase {
    func testAutomationResumesItsOwnSampleWithoutChangingManualReadingCopy() throws {
        let suite = "vr.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manual = try XCTUnwrap(DebugFixture.open(arguments: ["-vr-fixture", "fresh"], defaults: defaults))
        let auto = try XCTUnwrap(DebugFixture.open(arguments: ["-vr-fixture", "fresh", "-vr-automation"], defaults: defaults))
        XCTAssertNotEqual(manual.root, auto.root)
        let cloud = try XCTUnwrap(DebugFixture.open(arguments: ["-vr-fixture", "fresh", "-vr-automation", "-vr-cloud"],
                                                    defaults: defaults))
        XCTAssertTrue(cloud.root.path.hasPrefix(URL.temporaryDirectory.path))
        XCTAssertFalse(cloud.makeSession().cloudSettings.localOnly)
        XCTAssertTrue(cloud.makeSession().cloudSettings.hasKey)
        XCTAssertTrue(auto.makeSession().cloudSettings.localOnly)
        XCTAssertEqual(DebugFixture.open(arguments: ["-vr-fixture", "resume"], defaults: defaults)?.root, manual.root)
        XCTAssertEqual(DebugFixture.open(arguments: ["-vr-fixture", "resume", "-vr-automation"], defaults: defaults)?.root,
                       auto.root)
        XCTAssertNil(DebugFixture.open(arguments: ["-vr-automation"], defaults: defaults))
    }

    func testAppTargetsOneIPadReadingWindow() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(info["UIDeviceFamily"] as? [Int], [2])
        let scenes = try XCTUnwrap(info["UIApplicationSceneManifest"] as? [String: Any])
        XCTAssertEqual(scenes["UIApplicationSupportsMultipleScenes"] as? Bool, false)
        let rotations = try XCTUnwrap(info["UISupportedInterfaceOrientations~ipad"] as? [String])
        XCTAssertEqual(rotations.count, 4)
    }

    func testTenLayoutCyclesKeepThreePagePoints() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let known = [CGPoint(x: 72,y: 72), CGPoint(x: 540,y: 72), CGPoint(x: 306,y: 720)]

        func measure() throws -> PageGeometry {
            let box = page.bounds(for: .cropBox)
            let onScreen = reader.pdf.convert(box, from: page)
            return try PageGeometry.measuring(size: onScreen.size, crop: box, rotation: page.rotation) { point in
                let viewPoint = CGPoint(x: onScreen.minX + point.x, y: onScreen.minY + point.y)
                return reader.pdf.convert(viewPoint, to: page)
            }
        }
        let initial = try measure()
        var maximum: CGFloat = 0
        for _ in 0..<10 {
            reader.pdf.scaleFactor = reader.fitScale * 2
            reader.pdf.layoutDocumentView()
            reader.pdf.scaleFactor = reader.fitScale
            reader.pdf.layoutDocumentView()
            reader.captureState()
            for size in [CGSize(width: 650,height: 900),CGSize(width: 720,height: 1000),
                         CGSize(width: 1000,height: 900)] {
                reader.view.frame.size = size
                reader.view.setNeedsLayout()
                reader.view.layoutIfNeeded()
                reader.captureState()
            }
            reader.go(toPage: 2)
            reader.go(toPage: 0)
            reader.view.layoutIfNeeded()
            let displayed = try measure()
            let mapping = try initial.map(to: displayed)
            let frame = reader.pdf.convert(page.bounds(for: .cropBox), from: page)
            for p in known {
                let canvas = p.applying(initial.canvasToPage.inverted()).applying(mapping)
                let check = reader.pdf.convert(.init(x: frame.minX + canvas.x,y: frame.minY + canvas.y), to: page)
                maximum = max(maximum, hypot(check.x - p.x, check.y - p.y))
            }
        }
        print("SIMULATED_LAYOUT_MAX_PDF_POINTS",maximum)
        XCTAssertLessThanOrEqual(maximum,0.5)
    }

    func testInkPaletteHasDragIndicator() {
        XCTAssertNotNil(UIImage(systemName: InkPalette.gripSymbol))
    }

    func testSavedStatusWaitsForDraftAndInk() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let key = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        session.apply(.explain, to: CardSample.anchor(page: 0,book: key.bookID))
        let id = try XCTUnwrap(session.activeCardID)
        session.setDraft("正在写的草稿",cardID: id)
        XCTAssertFalse(session.canReportSaved)
        session.closeConversation()
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        let token = session.ink.attach(key)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(2), for:key, token:token))
        XCTAssertFalse(session.canReportSaved)
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        session.saveFailed = true
        XCTAssertFalse(session.canReportSaved)
    }

    func testResumeAcrossChapterBoundary() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let (key, ids, before) = try await saveReading(in: root)
        let next = ReaderSession(root: root.appending(path: "Books"))
        await next.restore()
        let book = try XCTUnwrap(next.book)
        XCTAssertEqual(book.chapters.map(\.pages), [0..<2, 2..<4, 4..<5])
        XCTAssertEqual(next.page, 2)
        XCTAssertEqual(next.chapterItems.map(\.id), ids)
        XCTAssertEqual(next.record.cards[ids[0]]?.conversation.draft, "stride 2")
        XCTAssertEqual(next.record.cards[ids[0]]?.conversation.messages.count, 1)
        XCTAssertEqual(next.tools.color, .red)
        XCTAssertEqual(next.tools.current, .pen)
        let disk = try await next.store.loadInk(key)
        let picture = try PKDrawing(data: XCTUnwrap(disk?.drawingData))
        XCTAssertEqual(picture.strokes.count, 1)
        XCTAssertEqual(next.record.cards[ids[0]]?.attachments.count, 1)
        let reader = ReaderController(session: next)
        next.controller = reader
        reader.loadViewIfNeeded()
        defer { reader.stop() }
        reader.view.frame = CGRect(x: 0, y: 0, width: 820, height: 720)
        reader.open(book)
        reader.view.layoutIfNeeded()
        reader.go(toPage: 4)
        XCTAssertEqual(next.chapter?.pages, 4..<5)
        XCTAssertTrue(next.chapterItems.isEmpty)
        reader.go(toPage: 2)
        XCTAssertEqual(next.chapterItems.map(\.id), ids)
        XCTAssertEqual(next.record.cards[ids[0]]?.conversation.draft, "stride 2")
        XCTAssertEqual(try Data(contentsOf: book.url), before)
        XCTAssertEqual(try Data(contentsOf: root.appending(path: "demo.pdf")),before)
        await next.flush()
    }

    private func saveReading(in root: URL) async throws -> (PageKey, [UUID], Data) {
        let reader = try await testReader(in: root, pages: 5)
        let session = reader.session
        defer { reader.stop() }
        let book = try XCTUnwrap(session.book)
        let bytes = try Data(contentsOf: book.url)
        let doc = try XCTUnwrap(reader.pdf.document)
        let second = try XCTUnwrap(doc.page(at: 2))
        reader.go(toPage: 2)
        let words = doc.findString("stride", withOptions: []).filter { $0.pages.first === second }
        XCTAssertEqual(words.count, 2)
        for word in words {
            let source = try XCTUnwrap(reader.selection.anchor(from: word, in: doc, bookID: book.id))
            session.apply(.mark(.green), to: source)
        }
        let ids = session.chapterItems.map(\.id)
        XCTAssertEqual(ids.count, 2)
        let id = try XCTUnwrap(ids.first)
        session.openExplanation(cardID: id)
        for _ in 0..<80 where session.record.cards[id]?.conversation.pendingID != nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        session.setDraft("stride 2", cardID: id)
        session.closeConversation()
        session.tools.choose(.pen)
        session.tools.color = .red
        let key = PageKey(bookID: book.id, index: 2)
        let page = DrawingSample.make(1)
        let token = session.ink.attach(key)
        XCTAssertTrue(session.ink.accept(page, for: key, token: token))
        let drawing = try PKDrawing(data: page.drawingData)
        session.beginLasso()
        session.finishLoop(drawing: drawing, polygon: LassoSample.square, page: key, geometry: page.geometry)
        let copy = try XCTUnwrap(session.attachmentPreview)
        try await session.commitAttachment(.append(id, copy))
        await session.flush()
        XCTAssertFalse(session.saveFailed)
        return (key, ids, bytes)
    }
}
