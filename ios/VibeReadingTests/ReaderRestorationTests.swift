import XCTest
import PDFKit
import PencilKit
@testable import VibeReading

@MainActor
final class ReaderRestorationTests: XCTestCase {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let key = PageKey(bookID:"book",index:48)
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root.appending(path: key.bookID), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at:root) }

    func testFirstMarkFollowsDurableSaveNotAnExistingCardOrRefinement() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book?.id)
        let old = CardSample.anchor(page: 0, book: book)
        let id = session.record.cards.upsert(old, action: .mark(.yellow))
        session.apply(.mark(.blue), to: old)
        session.apply(.mark(.blue), to: CardSample.anchor(at: 25, page: 0, book: book), refining: id)
        await session.flush()
        XCTAssertNil(session.toast)
        session.apply(.explain, to: CardSample.anchor(at: 55, page: 0, book: book))
        XCTAssertNil(session.toast)
        await session.flush()
        XCTAssertEqual(session.toast, "已存入本章卡片")
        XCTAssertTrue(session.showsSidebar)
        session.toast = nil
        session.apply(.mark(.yellow), to: CardSample.anchor(at: 75, page: 0, book: book))
        await session.flush()
        XCTAssertNil(session.toast)
    }

    func testFailedFirstMarkWaitsForRetryAndDoesNotCelebrateDeletedCards() async throws {
        let full = root.appending(path: "full")
        let session = ReaderSession(root: root.appending(path: "Books")) { data, url in
            if FileManager.default.fileExists(atPath: full.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: url)
        }
        let reader = try await testReader(in: root, session: session)
        defer { reader.stop() }
        let anchor = CardSample.anchor(page: 0, book: try XCTUnwrap(session.book?.id))
        let removed = try XCTUnwrap(session.apply(.mark(.yellow), to: anchor))
        session.deleteCard(removed)
        await session.flush()
        XCTAssertNil(session.toast)
        try Data().write(to: full)
        session.apply(.mark(.yellow), to: anchor)
        await session.flush()
        XCTAssertTrue(session.saveFailed)
        XCTAssertNil(session.toast)
        try FileManager.default.removeItem(at: full)
        await session.retry()
        XCTAssertFalse(session.saveFailed)
        XCTAssertEqual(session.toast, "已存入本章卡片")
        XCTAssertFalse(session.showsSidebar)
    }

    func testFirstNonEmptyInkSaveIsIndependentOfTextAndIgnoresEmptyErase() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        let token = session.ink.attach(page)
        func save(_ drawing: PKDrawing, _ revision: UInt64) async {
            session.ink.enqueue(drawing, geometry: DrawingSample.geometry, revision: revision, key: page, token: token)
            await session.flush()
        }
        await save(PKDrawing(), 1)
        XCTAssertNil(session.toast)
        await save(PKDrawing(strokes: [DrawingSample.stroke()]), 2)
        XCTAssertEqual(session.toast, "已保存到原页")
        session.toast = nil
        await save(PKDrawing(strokes: [DrawingSample.stroke(y: 128)]), 3)
        XCTAssertNil(session.toast)
        session.apply(.mark(.yellow), to: CardSample.anchor(page: 0, book: page.bookID))
        await session.flush()
        XCTAssertEqual(session.toast, "已存入本章卡片")
    }

    func testDeletingFirstCardImmediatelyClearsConflictingSaveFeedback() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let anchor = CardSample.anchor(page: 0, book: try XCTUnwrap(session.book?.id))
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: anchor))
        await session.flush()
        XCTAssertEqual(session.toast, "已存入本章卡片")
        session.deleteCard(id)
        XCTAssertNotNil(session.removals.last)
        XCTAssertNil(session.toast)
        session.undoRemoval()
        await session.flush()
        XCTAssertNotNil(session.record.cards[id])
        XCTAssertNil(session.toast)
    }

    func testDelayedFirstMarkHintDoesNotReappearWhenRemarkingExistingCard() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        session.notice("请核对原文")
        let book = try XCTUnwrap(session.book?.id)
        let id = try XCTUnwrap(session.apply(.mark(.yellow), to: CardSample.anchor(page: 0, book: book)))
        session.editCard(id, title: "保留内容", note: "")
        await session.flush()
        session.removeHighlight(id)
        await session.flush()
        XCTAssertEqual(session.toast, "请核对原文")
        session.toast = nil
        session.remark(id)
        await session.flush()
        XCTAssertNil(session.toast)
        session.apply(.mark(.yellow), to: CardSample.anchor(at: 72, page: 0, book: book))
        await session.flush()
        XCTAssertEqual(session.toast, "已存入本章卡片")
    }

    func testFirstSaveHintsRemainDismissedAcrossSessionsInOneLibrary() async throws {
        let suite = "reader.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let books = root.appending(path: "Books")
        let session = ReaderSession(root: books, tipDefaults: defaults)
        let reader = try await testReader(in: root, session: session)
        let page = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        session.apply(.mark(.yellow), to: CardSample.anchor(page: 0, book: page.bookID))
        await session.flush()
        XCTAssertEqual(session.toast, "已存入本章卡片")
        reader.stop()
        let restored = ReaderSession(root: books, tipDefaults: defaults)
        await restored.restore()
        XCTAssertEqual(restored.book?.id, page.bookID)
        restored.apply(.mark(.yellow), to: CardSample.anchor(at: 66, page: 0, book: page.bookID))
        await restored.flush()
        XCTAssertNil(restored.toast)
        let token = restored.ink.attach(page)
        restored.ink.enqueue(PKDrawing(strokes: [DrawingSample.stroke()]), geometry: DrawingSample.geometry,
                             revision: 1, key: page, token: token)
        await restored.flush()
        XCTAssertEqual(restored.toast, "已保存到原页")
        let third = ReaderSession(root: books, tipDefaults: defaults)
        await third.restore()
        let nextToken = third.ink.attach(page)
        third.ink.enqueue(PKDrawing(strokes: [DrawingSample.stroke(y: 96)]), geometry: DrawingSample.geometry,
                          revision: 2, key: page, token: nextToken)
        await third.flush()
        XCTAssertNil(third.toast)
    }

    func testFirstInkHintWaitsForRetryAndStaysSilentIfErasedBeforeRetry() async throws {
        let full = root.appending(path: "full")
        let session = ReaderSession(root: root.appending(path: "Books")) { data, url in
            if url.pathExtension == "plist" && FileManager.default.fileExists(atPath: full.path) {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try AtomicFiles.write(data, to: url)
        }
        let reader = try await testReader(in: root, session: session)
        defer { reader.stop() }
        let page = PageKey(bookID: try XCTUnwrap(session.book?.id), index: 0)
        let token = session.ink.attach(page)
        for n in 1...2 {
            try Data().write(to: full)
            session.ink.enqueue(PKDrawing(strokes: [DrawingSample.stroke()]), geometry: DrawingSample.geometry,
                                revision: UInt64(n * 2), key: page, token: token)
            await session.flush()
            XCTAssertTrue(session.saveFailed)
            XCTAssertNil(session.toast)
            if n == 1 {
                session.ink.enqueue(PKDrawing(), geometry: DrawingSample.geometry, revision: 3, key: page, token: token)
                await session.flush()
            }
            try FileManager.default.removeItem(at: full)
            await session.retry()
            XCTAssertFalse(session.saveFailed)
            XCTAssertEqual(session.toast, n == 1 ? nil : "已保存到原页")
        }
    }

    func testFailedInkSurvivesDetachRetryAndMoreWriting() async throws {
        let disk = ReaderStore(root: root)
        _ = try await disk.saveInk(DrawingSample.make(1), for: key)
        let full = root.appending(path: "out-of-space")
        try Data().write(to: full)
        let session = ReaderSession(root: root) { data, file in
            if FileManager.default.fileExists(atPath: full.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(data, to: file)
        }
        let ink = session.ink
        let first = ink.attach(key)
        let original = try await ink.restore(key, token: first)
        var drawing = try PKDrawing(data: XCTUnwrap(original).drawingData)
        drawing.strokes.append(DrawingSample.stroke(y: 140))
        ink.enqueue(drawing, geometry: DrawingSample.geometry, revision: 2, key: key, token: first)
        await session.flush()
        XCTAssertTrue(session.saveFailed)
        let previous = try await disk.loadInk(key)
        XCTAssertEqual(previous?.revision, 1)
        ink.detach(key, token: first)
        let second = ink.attach(key)
        let restored = try await ink.restore(key, token: second)
        var reloaded = try PKDrawing(data: XCTUnwrap(restored).drawingData)
        XCTAssertEqual(restored?.revision, 2)
        XCTAssertEqual(reloaded.strokes.count, 2)
        reloaded.strokes.append(DrawingSample.stroke(y: 210))
        ink.enqueue(reloaded, geometry: DrawingSample.geometry, revision: try XCTUnwrap(restored).revision + 1,
                    key: key, token: second)
        await session.flush()
        try FileManager.default.removeItem(at: full)
        await session.retry()
        XCTAssertFalse(session.saveFailed)
        let confirmed = try await disk.loadInk(key)
        let saved = try PKDrawing(data: XCTUnwrap(confirmed).drawingData)
        XCTAssertEqual(confirmed?.revision, 3)
        XCTAssertEqual(saved.strokes.map { $0.path[0].location.y }, [70, 140, 210])
    }

    func testRejectedInkRevisionDoesNotReportSuccessOrRemainCached() async throws {
        let store = ReaderStore(root: root)
        _ = try await store.saveInk(DrawingSample.make(5), for: key)
        let ink = InkSession(store: store)
        let token = ink.attach(key)
        var results: [Bool] = []
        ink.writeResult = { results.append($0.success) }
        ink.enqueue(PKDrawing(), geometry: DrawingSample.geometry, revision: 4, key: key, token: token)
        await ink.flush()
        XCTAssertEqual(results, [false])
        let restored = try await ink.restore(key, token: token)
        XCTAssertEqual(restored?.revision, 5)
    }

    func testRetryCannotReportSavedWhenDiskAlreadyHasNewerRecord() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        await session.flush()
        let bookID = try XCTUnwrap(session.book?.id)
        let disk = ReaderStore(root: root.appending(path: "Books"))
        var newer = session.record
        newer.revision += 4
        newer.color = .red
        _ = try await disk.saveRecord(newer, for: bookID)
        session.tools.color = .blue
        await session.flush()
        XCTAssertTrue(session.saveFailed)
        await session.retry()
        XCTAssertTrue(session.saveFailed)
        XCTAssertFalse(session.canReportSaved)
        XCTAssertNotNil(session.message)
        // 同一份过期记录即使又保存多次，修订号追上磁盘也不能覆盖冲突文件。
        for _ in 0..<5 {
            session.changed(immediate: true)
            await session.flush()
        }
        await session.retry()
        XCTAssertFalse(session.canReportSaved)
        let original = try await disk.loadRecord(bookID)
        XCTAssertEqual(original?.color, .red)
        XCTAssertEqual(original?.revision, newer.revision)
    }

    func testRetryOfFailedInkDoesNotAcknowledgeCompetingDiskRevision() async throws {
        let disk = ReaderStore(root: root)
        let session = ReaderSession(root: root) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let token = session.ink.attach(key)
        session.ink.enqueue(PKDrawing(strokes: [DrawingSample.stroke()]), geometry: DrawingSample.geometry,
                            revision: 1, key: key, token: token)
        await session.flush()
        XCTAssertTrue(session.saveFailed)
        _ = try await disk.saveInk(DrawingSample.make(2, empty: true), for: key)
        await session.retry()
        XCTAssertTrue(session.saveFailed)
        XCTAssertNotNil(session.message)
        await session.retry()
        XCTAssertTrue(session.saveFailed)
        let saved = try await disk.loadInk(key)
        XCTAssertEqual(saved?.revision, 2)
        XCTAssertTrue(try PKDrawing(data: XCTUnwrap(saved).drawingData).strokes.isEmpty)
    }

    func testStalePageTokenCannotRestoreCachedInk() async throws {
        let session = InkSession()
        let old = session.attach(key)
        XCTAssertTrue(session.accept(DrawingSample.make(1), for: key, token: old))
        let current = session.attach(key)
        do {
            _ = try await session.restore(key, token: old)
            XCTFail("旧画布不应恢复已由新画布接管的内容")
        } catch is CancellationError { }
        let available = try await session.restore(key, token: current)
        XCTAssertEqual(available?.revision, 1)
    }

    private func readyLayer(in reader: ReaderController, page: PDFPage) async throws -> InkCanvas {
        let pdf = reader.pdf
        let layer = try XCTUnwrap(reader.overlays.pdfView(pdf, overlayViewFor: page) as? InkCanvas)
        if layer.superview == nil {
            layer.frame = pdf.convert(page.bounds(for: .cropBox), from: page)
            pdf.addSubview(layer)
        }
        reader.session.tools.choose(.pencil)
        reader.refreshTools()
        for _ in 0..<100 where !layer.canvas.isDrawingEnabled {
            layer.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(layer.canvas.isDrawingEnabled)
        await reader.session.flush()
        return layer
    }

    func testLibraryReturnRetainsCanvasForLatePressureAndReleasesItAfterClosingBook() async throws {
        let session = ReaderSession(root: root.appending(path: "Books"))
        let host = PDFReaderHost()
        var reader: ReaderController? = try await testReader(in: root, session: session)
        XCTAssertTrue(host.connect(session) === reader)
        let page = try XCTUnwrap(reader?.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: XCTUnwrap(reader), page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(estimated: true)])
        layer.canvasViewDrawingDidChange(canvas)
        layer.pencilLifted(expectingUpdates: true)
        layer.canvasViewDidEndUsingTool(canvas)
        XCTAssertTrue(session.canNavigate)
        reader?.stop()
        reader = nil
        await session.flush()
        XCTAssertTrue(session.inkSaving)
        let resumed = host.connect(session)
        XCTAssertTrue(resumed.pdf.document === page.document)
        XCTAssertTrue(resumed.overlays.pdfView(resumed.pdf, overlayViewFor: page) === layer)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.canvasViewDrawingDidChange(canvas)
        await session.flush()
        XCTAssertFalse(session.inkSaving)
        let disk = try await session.store.loadInk(layer.key)
        let final = try PKDrawing(data: XCTUnwrap(disk).drawingData)
        XCTAssertEqual(final.strokes.first?.path[2].force ?? 0, 0.87, accuracy: 0.001)
        resumed.stop()
        let books = try await session.library.shelf()
        _ = try await session.deleteBook(XCTUnwrap(books.first))
        host.clear()
        XCTAssertNil(session.controller)
        XCTAssertNil(session.book)
    }

    func testLateFirstStrokeAndPencilCancelCanCompleteWhileLibraryIsVisible() async throws {
        let session = ReaderSession(root: root.appending(path: "Books"))
        let host = PDFReaderHost()
        var reader: ReaderController? = try await testReader(in: root, session: session)
        XCTAssertTrue(host.connect(session) === reader)
        let page = try XCTUnwrap(reader?.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: XCTUnwrap(reader), page: page)
        layer.canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(layer.canvas)
        layer.canvasViewDidEndUsingTool(layer.canvas)
        reader?.stop()
        reader = nil
        XCTAssertTrue(session.inkSaving)
        layer.canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.canvasViewDrawingDidChange(layer.canvas)
        await session.flush()
        let stored = try await session.store.loadInk(layer.key)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(stored).drawingData).strokes.count, 1)
        XCTAssertFalse(session.inkSaving)
        let reopened = host.connect(session)
        layer.canvasViewDidBeginUsingTool(layer.canvas)
        layer.canvasViewDidEndUsingTool(layer.canvas)
        reopened.stop()
        XCTAssertTrue(session.inkSaving)
        layer.cancelPencil()
        await session.flush()
        XCTAssertFalse(session.inkSaving)
        host.clear()
    }

    func testPreLiftEditEndsWhenAllPencilEstimatesHaveArrived() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.canvasViewDrawingDidChange(canvas)
        layer.canvasViewDidEndUsingTool(canvas)
        layer.pencilLifted(expectingUpdates: false)
        await reader.session.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(reader.session.canReportSaved)
    }

    func testFinalPressureAfterEndAndDetachReachesStartingPage() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        // 用真实的页画布和委托顺序，显式触发通知，避免系统异步发送程序赋值的重复通知。
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(estimated: true)])
        layer.canvasViewDrawingDidChange(canvas)
        layer.pencilLifted(expectingUpdates: true)
        layer.canvasViewDidEndUsingTool(canvas)
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)
        await session.flush()
        XCTAssertFalse(session.canReportSaved)
        XCTAssertTrue(layer.awaitingInk)
        // 离屏后再收到同一份估计压力的通知，仍需保留本笔，等真实压力到达。
        layer.canvasViewDrawingDidChange(canvas)
        XCTAssertTrue(layer.awaitingInk)
        XCTAssertFalse(session.canReportSaved)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.canvasViewDrawingDidChange(canvas)
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        let stored = try await session.store.loadInk(layer.key)
        let final = try PKDrawing(data: XCTUnwrap(stored).drawingData)
        XCTAssertEqual(final.strokes.first?.path[2].force ?? 0, 0.87, accuracy: 0.001)
        let newLayer = try await readyLayer(in: reader, page: page)
        XCTAssertEqual(newLayer.canvas.drawing.strokes.first?.path[2].force ?? 0, 0.87, accuracy: 0.001)
    }

    func testUnchangedCallbackAfterPageExitCannotDiscardTheLateStroke() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(y: 82)])
        layer.canvasViewDrawingDidChange(canvas)
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.pencilLifted(expectingUpdates: true)
        layer.canvasViewDidEndUsingTool(canvas)
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)

        // 画布离屏后先收到旧图的重复通知，内容仍然只有上一笔。
        layer.canvasViewDrawingDidChange(canvas)
        XCTAssertTrue(layer.awaitingInk)
        XCTAssertTrue(session.inkSaving)
        XCTAssertFalse(session.canReportSaved)
        canvas.drawing = PKDrawing(strokes: canvas.drawing.strokes + [DrawingSample.stroke(y: 164)])
        layer.canvasViewDrawingDidChange(canvas)
        await session.ink.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertFalse(session.inkSaving)
        let disk = ReaderStore(root: root.appending(path: "Books"))
        let stored = try await disk.loadInk(layer.key)
        let drawing = try PKDrawing(data: XCTUnwrap(stored).drawingData)
        XCTAssertEqual(drawing.strokes.map { $0.path[0].location.y }, [82, 164])
    }

    func testEmptyChangeWhileWritingCannotConfirmAnUnsavedStroke() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.canvasViewDrawingDidChange(canvas)
        layer.pencilLifted(expectingUpdates: false)
        layer.canvasViewDidEndUsingTool(canvas)
        XCTAssertTrue(layer.awaitingInk)
        XCTAssertFalse(session.canReportSaved)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.canvasViewDrawingDidChange(canvas)
        await session.ink.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(session.canReportSaved)
    }

    func testEndCaptureBeforeFirstChangeCallbackStillFinishesSaving() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.pencilLifted(expectingUpdates: true)
        layer.canvasViewDidEndUsingTool(canvas)
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)
        await session.ink.flush()
        XCTAssertTrue(layer.awaitingInk)
        // 抬笔时已写过本次新图，稍后的正式通知无需再改一次 drawing。
        layer.canvasViewDrawingDidChange(canvas)
        await session.ink.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(session.canReportSaved)
        let stored = try await session.store.loadInk(layer.key)
        XCTAssertEqual(stored?.revision, 1)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(stored).drawingData).strokes.count, 1)
    }

    func testSavedWaitsForFirstChangeAfterLiftButNotForEmptyErase() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        XCTAssertTrue(session.canReportSaved)
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.canvasViewDidEndUsingTool(canvas)
        await session.flush()
        XCTAssertFalse(session.canReportSaved)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.canvasViewDrawingDidChange(canvas)
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        session.tools.choose(.eraser)
        reader.refreshTools()
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.canvasViewDidEndUsingTool(canvas)
        await session.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(session.canReportSaved)
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)
        XCTAssertFalse(reader.overlays.pdfView(reader.pdf, overlayViewFor: page) === layer)
    }

    func testEmptyEraseCannotDiscardPreviousLateStrokeOnPageExit() async throws {
        try await checkLateStrokeAfterInterruption(erase: true)
    }

    func testCancelledNextStrokeCannotDiscardPreviousLateStrokeOnPageExit() async throws {
        try await checkLateStrokeAfterInterruption(erase: false)
    }

    private func checkLateStrokeAfterInterruption(erase: Bool) async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.pencilLifted(expectingUpdates: true)
        layer.canvasViewDidEndUsingTool(canvas)
        XCTAssertTrue(layer.awaitingInk)

        // 上一笔的第一份有效绘图还没送达。后一次操作本身没有产生新图。
        if erase {
            session.tools.choose(.eraser)
            reader.refreshTools()
            XCTAssertTrue(canvas.tool is PKEraserTool)
        }
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.canvasViewDrawingDidChange(canvas)
        if erase { layer.canvasViewDidEndUsingTool(canvas) }
        else { layer.cancelPencil() }
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)
        await session.flush()
        XCTAssertTrue(layer.awaitingInk)
        XCTAssertFalse(session.canReportSaved)

        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(y: 113)])
        layer.canvasViewDrawingDidChange(canvas)
        await session.ink.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(session.canReportSaved)
        let disk = ReaderStore(root: root.appending(path: "Books"))
        let saved = try await disk.loadInk(layer.key)
        let drawing = try PKDrawing(data: XCTUnwrap(saved).drawingData)
        XCTAssertEqual(drawing.strokes.map { $0.path[0].location.y }, [113])
        let other = try await disk.loadInk(.init(bookID: layer.key.bookID, index: 1))
        XCTAssertNil(other)
    }

    func testNextEmptyEraseDoesNotMaskFirstNotificationOfCapturedStroke() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke()])
        layer.pencilLifted(expectingUpdates: true)
        layer.canvasViewDidEndUsingTool(canvas)
        reader.session.tools.choose(.eraser)
        reader.refreshTools()
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.canvasViewDidEndUsingTool(canvas)
        await reader.session.flush()
        XCTAssertTrue(layer.awaitingInk)
        XCTAssertFalse(reader.session.canReportSaved)
        layer.canvasViewDrawingDidChange(canvas)
        await reader.session.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(reader.session.canReportSaved)
    }

    func testDelayedNotificationOfCapturedStrokeCannotConfirmNextStroke() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        layer.canvasViewDidBeginUsingTool(canvas)
        let first = DrawingSample.stroke(y: 40)
        canvas.drawing = PKDrawing(strokes: [first])
        layer.canvasViewDidEndUsingTool(canvas)
        layer.canvasViewDidBeginUsingTool(canvas)
        layer.canvasViewDrawingDidChange(canvas)
        layer.pencilLifted(expectingUpdates: false)
        layer.canvasViewDidEndUsingTool(canvas)
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)
        await reader.session.flush()
        XCTAssertTrue(layer.awaitingInk)
        XCTAssertFalse(reader.session.canReportSaved)
        canvas.drawing = PKDrawing(strokes: [first, DrawingSample.stroke(y: 120)])
        layer.canvasViewDrawingDidChange(canvas)
        await reader.session.ink.flush()
        XCTAssertTrue(reader.session.canReportSaved)
        let disk = ReaderStore(root: root.appending(path: "Books"))
        let saved = try await disk.loadInk(layer.key)
        let drawing = try PKDrawing(data: XCTUnwrap(saved).drawingData)
        XCTAssertEqual(drawing.strokes.map { $0.path[0].location.y }, [40, 120])
    }

    func testTwoMissingStrokesDeliveredSeparatelyStayAttachedUntilBothArrive() async throws {
        try await checkTwoLateStrokes(separate: true)
    }

    func testTwoMissingStrokesCanShareOneFinalDrawingNotification() async throws {
        try await checkTwoLateStrokes(separate: false)
    }

    private func checkTwoLateStrokes(separate: Bool) async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        let canvas = layer.canvas
        canvas.delegate = nil
        let old = DrawingSample.stroke(y: 20)
        canvas.drawing = PKDrawing(strokes: [old])
        layer.canvasViewDrawingDidChange(canvas)
        await reader.session.flush()
        for _ in 0..<2 {
            layer.canvasViewDidBeginUsingTool(canvas)
            layer.pencilLifted(expectingUpdates: true)
            layer.canvasViewDidEndUsingTool(canvas)
        }
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)
        let first = DrawingSample.stroke(y: 60)
        if separate {
            canvas.drawing = PKDrawing(strokes: [old, first])
            layer.canvasViewDrawingDidChange(canvas)
            layer.canvasViewDrawingDidChange(canvas)
            await reader.session.ink.flush()
            XCTAssertTrue(layer.awaitingInk)
            XCTAssertFalse(reader.session.canReportSaved)
        }
        canvas.drawing = PKDrawing(strokes: [old, first, DrawingSample.stroke(y: 160)])
        layer.canvasViewDrawingDidChange(canvas)
        await reader.session.ink.flush()
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(reader.session.canReportSaved)
        let disk = ReaderStore(root: root.appending(path: "Books"))
        let saved = try await disk.loadInk(layer.key)
        let drawing = try PKDrawing(data: XCTUnwrap(saved).drawingData)
        XCTAssertEqual(drawing.strokes.map { $0.path[0].location.y }, [20, 60, 160])
    }

    func testLatePencilAfterSwitchOnlySavesToPreviousBook() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let firstPage = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let old = try await readyLayer(in: reader, page: firstPage)
        old.canvas.delegate = nil
        old.canvasViewDidBeginUsingTool(old.canvas)
        old.pencilLifted(expectingUpdates: true)
        old.canvasViewDidEndUsingTool(old.canvas)
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: old, for: firstPage)

        let second = root.appending(path: "other.pdf")
        try SamplePDF.make(pages: 5).write(to: second)
        await session.load(second)
        let book = try XCTUnwrap(session.book)
        XCTAssertNotEqual(book.id, old.key.bookID)
        reader.open(book)
        reader.view.layoutIfNeeded()
        reader.refreshTools()
        await session.flush()
        XCTAssertFalse(session.canReportSaved)

        let shelf = try await session.library.shelf()
        let target = try XCTUnwrap(shelf.first)
        XCTAssertEqual(target.id, book.id)
        do { _ = try await session.deleteBook(target); XCTFail("前一本的末笔仍需要阅读控制器") }
        catch LibraryEditError.pendingInk { }
        XCTAssertEqual(session.book?.id, book.id)
        XCTAssertTrue(session.controller === reader)

        old.canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(y: 99)])
        old.canvasViewDrawingDidChange(old.canvas)
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        let disk = ReaderStore(root: root.appending(path: "Books"))
        let saved = try await disk.loadInk(old.key)
        let current = try await disk.loadInk(.init(bookID: book.id, index: 0))
        XCTAssertNil(current)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(saved).drawingData).strokes.first?.path[0].location.y, 99)
        XCTAssertEqual(session.book?.id, book.id)
        _ = try await session.deleteBook(target)
        XCTAssertNil(session.book)
        let stillSaved = try await disk.loadInk(old.key)
        XCTAssertEqual(stillSaved?.drawingData, saved?.drawingData)
    }

    func testCancelledPencilAfterEndReleasesDetachedPage() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let session = reader.session
        let page = try XCTUnwrap(reader.pdf.document?.page(at: 0))
        let layer = try await readyLayer(in: reader, page: page)
        layer.canvasViewDidBeginUsingTool(layer.canvas)
        layer.canvasViewDidEndUsingTool(layer.canvas)
        reader.overlays.pdfView(reader.pdf, willEndDisplayingOverlayView: layer, for: page)
        layer.cancelPencil()
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertFalse(reader.overlays.pdfView(reader.pdf, overlayViewFor: page) === layer)
        let saved = try await session.store.loadInk(layer.key)
        XCTAssertNil(saved)
    }

    func testEndBeforeDrawingChange() async throws {
        let session = ReaderSession(root: root)
        let provider = PageOverlayProvider(session: session, pdf: PDFView())
        let doc = try XCTUnwrap(PDFDocument(data: SamplePDF.make()))
        let pdf = PDFView()
        pdf.document = doc
        provider.bookID = key.bookID
        let page = try XCTUnwrap(doc.page(at: 0))
        let view = try XCTUnwrap(provider.pdfView(pdf, overlayViewFor: page) as? InkCanvas)
        view.canvasViewDidBeginUsingTool(view.canvas)
        view.canvasViewDidEndUsingTool(view.canvas)
        provider.pdfView(pdf, willEndDisplayingOverlayView: view, for: page)
        XCTAssertTrue(provider.pdfView(pdf, overlayViewFor: page) === view)
        let original = PageKey(bookID: key.bookID,index:0)
        XCTAssertTrue(session.ink.accept(DrawingSample.make(1),for:original,token:view.token))
        await session.flush()
        let disk = try await ReaderStore(root:root).loadInk(original)
        let other = try await ReaderStore(root:root).loadInk(.init(bookID:key.bookID,index:1))
        XCTAssertEqual(disk?.revision,1)
        XCTAssertNil(other)
    }

    func testRestoredCanvasDoesNotDirtyInk() async throws {
        let session = ReaderSession(root:root)
        let pdf = PDFView()
        let doc = try XCTUnwrap(PDFDocument(data: SamplePDF.make()))
        pdf.document = doc
        let provider = PageOverlayProvider(session:session,pdf:pdf)
        provider.bookID = key.bookID
        let original = PageKey(bookID:key.bookID,index:0)
        _ = try await session.store.saveInk(DrawingSample.make(7), for:original)
        let page = try XCTUnwrap(doc.page(at:0))
        let layer = try XCTUnwrap(provider.pdfView(pdf,overlayViewFor:page) as? InkCanvas)
        for _ in 0..<60 where layer.canvas.drawing.strokes.isEmpty {
            try await Task.sleep(for:.milliseconds(10))
        }
        XCTAssertEqual(layer.canvas.drawing.strokes.count,1)
        layer.capture()
        await session.flush()
        let disk = try await session.store.loadInk(original)
        XCTAssertEqual(disk?.revision,7)
    }

    func testPencilAttributesSurviveLateUpdate() async throws {
        let store = ReaderStore(root:root)
        _ = try await store.saveInk(DrawingSample.make(1,estimated:true),for:key)
        _ = try await store.saveInk(DrawingSample.make(2),for:key)
        let loaded = try await ReaderStore(root:root).loadInk(key)
        let drawing = try PKDrawing(data: XCTUnwrap(loaded).drawingData)
        let stroke = try XCTUnwrap(drawing.strokes.first)
        XCTAssertEqual(stroke.ink.inkType,.pencil)
        XCTAssertEqual(stroke.ink.color.cgColor.components?.prefix(3).last ?? 0,1,accuracy:0.01)
        XCTAssertEqual(stroke.path.count,4)
        for (point, expected) in zip(stroke.path,DrawingSample.samples) {
            XCTAssertEqual(point.force, expected.0, accuracy: 0.001)
            XCTAssertEqual(point.altitude, expected.1, accuracy: 0.001)
            let delta = point.azimuth - expected.2
            XCTAssertLessThan(abs(atan2(sin(delta),cos(delta))),0.001)
        }
    }

    func testRepeatedReopenUsesRotatedTargetWidthInsteadOfCoverWidth() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "mixed.pdf")
        let sample = try XCTUnwrap(PDFDocument(data: SamplePDF.make(pages: 5)))
        let target = try XCTUnwrap(sample.page(at: 2))
        target.setBounds(CGRect(x: 12, y: 28, width: 580, height: 740), for: .cropBox)
        target.rotation = 90
        try XCTUnwrap(sample.dataRepresentation()).write(to: file)
        let library = root.appending(path: "Books")
        let original = ReaderSession(root: library)
        await original.load(file)
        let point = CGPoint(x: 112, y: 398)
        original.savePosition(.init(pageIndex: 2, pagePoint: point, fitRatio: 1.5))
        await original.flush()

        // 每次都先显示普通封面，再让真实 PDFView 按存档恢复横版裁切页。
        for width: CGFloat in [960, 760] {
            let session = ReaderSession(root: library)
            await session.restore()
            let reader = ReaderController(session: session)
            defer { reader.stop() }
            session.controller = reader
            reader.loadViewIfNeeded()
            reader.view.frame = CGRect(x: 0, y: 0, width: width, height: 540)
            reader.open(try XCTUnwrap(session.book))
            reader.view.layoutIfNeeded()
            let pdf = reader.pdf
            let page = try XCTUnwrap(pdf.document?.page(at: 2))
            XCTAssertEqual(page.rotation, 90)
            XCTAssertTrue(pdf.currentPage === page)
            XCTAssertEqual(pdf.minScaleFactor, width / 740, accuracy: 0.01)
            XCTAssertEqual(pdf.scaleFactor, width / 740 * 1.5, accuracy: 0.01)
            let top = pdf.convert(CGPoint(x: pdf.bounds.midX, y: pdf.bounds.minY), to: page)
            XCTAssertEqual(top.x, point.x, accuracy: 2)
            XCTAssertEqual(top.y, point.y, accuracy: 2)
            await session.flush()
            let saved = try XCTUnwrap(session.record.position)
            XCTAssertEqual(saved.pageIndex, 2)
            XCTAssertEqual(saved.fitRatio, 1.5, accuracy: 0.01)
        }
    }

    func testReopenAtChapterSeamUsesVisibleChapterAndKeepsPriorTopAnchor() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "chapter-seam.pdf")
        let doc = try XCTUnwrap(PDFDocument(data: SamplePDF.make(pages: 5)))
        let next = try XCTUnwrap(doc.page(at: 2))
        next.rotation = 90
        try XCTUnwrap(doc.dataRepresentation()).write(to: file)
        let books = root.appending(path: "Books")
        let original = ReaderSession(root: books)
        await original.load(file)
        original.savePosition(.init(pageIndex: 1, pagePoint: CGPoint(x: 306, y: 75), fitRatio: 2))
        await original.flush()

        let session = ReaderSession(root: books)
        await session.restore()
        let reader = ReaderController(session: session)
        defer { reader.stop() }
        session.controller = reader
        reader.loadViewIfNeeded()
        reader.view.frame = CGRect(x: 0, y: 0, width: 960, height: 900)
        reader.open(try XCTUnwrap(session.book))
        reader.view.layoutIfNeeded()
        let pdf = reader.pdf
        let visible = try XCTUnwrap(pdf.document?.page(at: 2))
        let center = CGPoint(x: pdf.bounds.midX, y: pdf.bounds.midY)
        XCTAssertTrue(pdf.page(for: center, nearest: false) === visible)
        try await waitForCurrentPage(visible, in: reader)
        XCTAssertTrue(pdf.currentPage === visible)
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(session.chapter?.pages, 2..<4)
        XCTAssertEqual(pdf.minScaleFactor, 960.0 / 792, accuracy: 0.01)
        await session.flush()
        let saved = try XCTUnwrap(session.record.position)
        XCTAssertEqual(saved.pageIndex, 1)
        XCTAssertEqual(saved.pagePoint.y, 75, accuracy: 2)
        XCTAssertEqual(saved.fitRatio, 2, accuracy: 0.01)
    }

    func testRestoreAtDifferentWidth() async throws {
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories:true)
        let file = root.appendingPathComponent("training.pdf")
        try SamplePDF.make().write(to:file)
        let session = ReaderSession(root:root)
        await session.load(file)
        session.savePosition(.init(pageIndex:1, pagePoint:CGPoint(x:260,y:500), fitRatio:2))
        session.tools.choose(.pen)
        session.tools.color = .green
        session.showsSidebar = true
        await session.flush()
        let reopened = ReaderSession(root:root)
        await reopened.restore()
        let position = try XCTUnwrap(reopened.record.position)
        XCTAssertEqual(reopened.page,1)
        XCTAssertEqual(position.pagePoint,CGPoint(x:260,y:500))
        XCTAssertEqual(position.scale(fit:0.75,maximum:1.25),1.25)
        XCTAssertTrue(reopened.showsSidebar)
        XCTAssertEqual(reopened.tools.color,.green)
        XCTAssertEqual(reopened.tools.current,.pen)
        let reader = ReaderController(session:reopened)
        reader.loadViewIfNeeded()
        let book = try XCTUnwrap(reopened.book)
        reader.open(book)
        let original = reader.pdf.document
        reopened.showsSidebar.toggle()
        reader.open(book)
        XCTAssertTrue(reader.pdf.document === original)
    }
}
