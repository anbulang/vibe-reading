import PDFKit
import PencilKit
import XCTest
@testable import VibeReading

/// 合成的 PKDrawing 只校验存档、页面和画布的关系。笔尖与手掌需要另外实测。
@MainActor
final class InkInteractionTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let targets = [CGPoint(x: 72, y: 72), CGPoint(x: 540, y: 72), CGPoint(x: 306, y: 720)]

    private func openReader(rotatedCrop: Bool = false, initialInk: PKDrawing? = nil) async throws -> (ReaderController, UIWindow, PageKey) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { [root] in try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "calibration.pdf")
        let sample = try SamplePDF.make(pages: 5)
        let crop = CGRect(x: 12, y: 28, width: 580, height: 740)
        if rotatedCrop {
            let doc = try XCTUnwrap(PDFDocument(data: sample))
            for index in 0..<doc.pageCount {
                let page = try XCTUnwrap(doc.page(at: index))
                page.setBounds(crop, for: .cropBox)
                page.rotation = 90
            }
            try XCTUnwrap(doc.dataRepresentation()).write(to: file)
        } else {
            try sample.write(to: file)
        }
        let session = ReaderSession(root: root.appending(path: "Books"))
        await session.load(file)
        let book = try XCTUnwrap(session.book)
        let key = PageKey(bookID: book.id, index: 1)
        // 两种旧画布都是两倍尺寸。独立给出落点，避免由被测映射生成期望值。
        let geometry: PageGeometry
        let points: [CGPoint]
        if rotatedCrop {
            geometry = PageGeometry(canvasToPage: .init(a: 0, b: 0.5, c: 0.5, d: 0, tx: 12, ty: 28),
                                    crop: crop, rotation: 90)
            points = [.init(x: 88, y: 120), .init(x: 88, y: 1056), .init(x: 1384, y: 588)]
        } else {
            geometry = PageGeometry(canvasToPage: .init(a: 0.5, b: 0, c: 0, d: -0.5, tx: 0, ty: 792),
                                    crop: .init(x: 0, y: 0, width: 612, height: 792), rotation: 0)
            points = [.init(x: 144, y: 1440), .init(x: 1080, y: 1440), .init(x: 612, y: 144)]
        }
        let drawing = initialInk ?? PKDrawing(strokes: points.map { LassoSample.stroke([$0, CGPoint(x: $0.x + 8, y: $0.y)]) })
        let saved = try await session.store.saveInk(
            InkPage(revision: 7, geometry: geometry, drawingData: drawing.dataRepresentation()), for: key)
        XCTAssertTrue(saved)
        session.tools.choose(.pencil)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let container = UIViewController()
        window.rootViewController = container
        window.isHidden = false
        let reader = ReaderController(session: session)
        session.controller = reader
        container.addChild(reader)
        reader.view.frame = CGRect(x: 0, y: 0, width: 960, height: 720)
        container.view.addSubview(reader.view)
        reader.didMove(toParent: container)
        reader.open(book)
        reader.refreshTools()
        reader.view.layoutIfNeeded()
        reader.go(toPage: key.index)
        return (reader, window, key)
    }

    /// 只查找 PDFKit 实际挂载的本应用画布，不手动创建或定位覆盖层。
    private func canvas(_ reader: ReaderController, at key: PageKey) async throws -> InkCanvas {
        func lookup(_ view: UIView) -> InkCanvas? {
            if let layer = view as? InkCanvas, layer.key == key, layer.canvas.isDrawingEnabled { return layer }
            for child in view.subviews {
                if let layer = lookup(child) { return layer }
            }
            return nil
        }
        for _ in 0..<100 {
            reader.view.layoutIfNeeded()
            if let layer = lookup(reader.pdf) { return layer }
            try await Task.sleep(for: .milliseconds(15))
        }
        return try XCTUnwrap(lookup(reader.pdf), "未找到实际挂载的书写画布，第 \(key.index + 1) 页")
    }

    private func maximumError(_ reader: ReaderController, on key: PageKey) async throws -> CGFloat {
        let layer = try await canvas(reader, at: key)
        let page = try XCTUnwrap(reader.pdf.document?.page(at: key.index))
        XCTAssertTrue(layer.page === page)
        let strokes = layer.canvas.drawing.strokes
        XCTAssertEqual(strokes.count, targets.count)
        return try zip(strokes, targets).map { stroke, target in
            // 经过实际挂载的 UIView 层级换回 PDF 页内位置。
            let point = try XCTUnwrap(stroke.path.first).location.applying(stroke.transform)
            let actual = reader.pdf.convert(layer.canvas.convert(point, to: reader.pdf), to: page)
            return hypot(actual.x - target.x, actual.y - target.y)
        }.max() ?? .infinity
    }

    func testRestoredInkTracksThreeCrossesAcrossZoomResizeAndPageReturn() async throws {
        let (reader, window, key) = try await openReader()
        defer { reader.stop(); window.isHidden = true }
        let session = reader.session
        let before = try await session.store.loadInk(key)
        var maximum = try await maximumError(reader, on: key)
        for _ in 0..<10 {
            for scale: CGFloat in [2, 1] {
                reader.pdf.scaleFactor = reader.fitScale * scale
                reader.pdf.layoutDocumentView()
                XCTAssertEqual(reader.pdf.scaleFactor, reader.fitScale * scale, accuracy: 0.01)
                maximum = max(maximum, try await maximumError(reader, on: key))
            }
            for size in [CGSize(width: 624, height: 720), CGSize(width: 720, height: 960),
                         CGSize(width: 960, height: 720)] {
                reader.captureState()
                reader.view.frame.size = size
                reader.view.setNeedsLayout()
                reader.view.layoutIfNeeded()
                XCTAssertEqual(reader.pdf.bounds.size, size)
                maximum = max(maximum, try await maximumError(reader, on: key))
            }
            reader.go(toPage: 4)
            _ = try await canvas(reader, at: PageKey(bookID: key.bookID, index: 4))
            reader.go(toPage: key.index)
            maximum = max(maximum, try await maximumError(reader, on: key))
        }
        print("RESTORED_CANVAS_MAX_PDF_POINTS", maximum)
        XCTAssertLessThanOrEqual(maximum, 0.5)
        await session.flush()
        let after = try await session.store.loadInk(key)
        XCTAssertEqual(after?.revision, 7)
        XCTAssertEqual(after?.drawingData, before?.drawingData)
        XCTAssertEqual(after?.geometry, before?.geometry)
        XCTAssertTrue(session.record.cards.items.isEmpty)
    }

    func testRestoredInkTracksCrossesOnRotatedPageWithOffsetCrop() async throws {
        let (reader, window, key) = try await openReader(rotatedCrop: true)
        defer { reader.stop(); window.isHidden = true }
        let page = try XCTUnwrap(reader.pdf.document?.page(at: key.index))
        XCTAssertEqual(page.rotation, 90)
        XCTAssertEqual(page.bounds(for: .cropBox), CGRect(x: 12, y: 28, width: 580, height: 740))
        var maximum = try await maximumError(reader, on: key)
        for scale: CGFloat in [2, 3, 1] {
            reader.pdf.scaleFactor = reader.fitScale * scale
            reader.pdf.layoutDocumentView()
            XCTAssertEqual(reader.pdf.scaleFactor, reader.fitScale * scale, accuracy: 0.01)
            maximum = max(maximum, try await maximumError(reader, on: key))
        }
        print("ROTATED_CANVAS_MAX_PDF_POINTS", maximum)
        XCTAssertLessThanOrEqual(maximum, 0.5)
        await reader.session.flush()
        let after = try await reader.session.store.loadInk(key)
        XCTAssertEqual(after?.revision, 7)
        XCTAssertEqual(after?.geometry.rotation, 90)
    }

    func testStrokeAcrossPageEdgeStaysOnStartingPageAndNextPageNeedsANewStroke() async throws {
        let (reader, window, key) = try await openReader()
        defer { reader.stop(); window.isHidden = true }
        let session = reader.session
        let first = try await canvas(reader, at: key)
        let next = PageKey(bookID: key.bookID, index: key.index + 1)
        let edge = first.canvas.bounds.maxY
        let crossing = LassoSample.stroke([.init(x: 200, y: edge - 40), .init(x: 200, y: edge + 40)])
        let start = first.canvas.convert(crossing.path[0].location, to: first)
        let end = first.canvas.convert(crossing.path[1].location, to: first)
        XCTAssertTrue(first.clipsToBounds)
        XCTAssertTrue(first.bounds.contains(start))
        XCTAssertFalse(first.bounds.contains(end))
        XCTAssertNil(first.hitTest(end, with: nil))

        // 分离委托回调与程序赋值。抬笔时还没有最终笔画，换页后才收到末笔。
        await session.flush()
        XCTAssertTrue(session.canReportSaved)
        first.canvas.delegate = nil
        first.canvasViewDidBeginUsingTool(first.canvas)
        reader.go(toPage: next.index)
        XCTAssertEqual(session.page, key.index)
        first.pencilLifted(expectingUpdates: true)
        first.canvasViewDidEndUsingTool(first.canvas)
        reader.go(toPage: next.index)
        let second = try await canvas(reader, at: next)
        XCTAssertEqual(session.page, next.index)
        await session.flush()
        XCTAssertTrue(first.awaitingInk)
        XCTAssertTrue(session.inkSaving)
        XCTAssertFalse(session.canReportSaved)
        first.canvas.drawing = PKDrawing(strokes: first.canvas.drawing.strokes + [crossing])
        first.canvasViewDrawingDidChange(first.canvas)
        // 此处只等已有的落盘任务。session.flush() 会遍历仍在屏幕内的画布并再采一次笔。
        await session.ink.flush()
        XCTAssertFalse(first.awaitingInk)
        XCTAssertFalse(session.inkSaving)
        let disk = ReaderStore(root: root.appending(path: "Books"))
        let firstSaved = try await disk.loadInk(key)
        let old = try XCTUnwrap(firstSaved)
        let original = try PKDrawing(data: old.drawingData)
        XCTAssertEqual(original.strokes.count, 4)
        XCTAssertEqual(original.strokes.last?.path.last?.location, crossing.path.last?.location)
        XCTAssertFalse(StrokeSelection.contains(try XCTUnwrap(original.strokes.last), geometry: old.geometry))
        let empty = try await disk.loadInk(next)
        XCTAssertNil(empty)
        XCTAssertTrue(second.canvas.drawing.strokes.isEmpty)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        await session.flush()
        XCTAssertTrue(session.canReportSaved)

        second.canvas.delegate = nil
        second.canvasViewDidBeginUsingTool(second.canvas)
        second.canvas.drawing = PKDrawing(strokes: [DrawingSample.stroke(y: 85)])
        second.canvasViewDrawingDidChange(second.canvas)
        second.pencilLifted(expectingUpdates: false)
        second.canvasViewDidEndUsingTool(second.canvas)
        await session.flush()
        let unchanged = try await disk.loadInk(key)
        XCTAssertEqual(unchanged?.drawingData, old.drawingData)
        let secondSaved = try await disk.loadInk(next)
        let fresh = try PKDrawing(data: XCTUnwrap(secondSaved).drawingData)
        XCTAssertEqual(fresh.strokes.count, 1)
        XCTAssertEqual(fresh.strokes.first?.path.first?.location.y, 85)
        XCTAssertTrue(session.record.cards.items.isEmpty)
    }

    func testBorderNoticeAlsoCoversAStrokeThatOnlyEndsOutside() async throws {
        let (reader, window, key) = try await openReader()
        defer { reader.stop(); window.isHidden = true }
        let session = reader.session
        let layer = try await canvas(reader, at: key)
        let inside = CGPoint(x: layer.bounds.midX, y: layer.bounds.maxY - 8)
        let outside = CGPoint(x: inside.x, y: layer.bounds.maxY + 8)

        layer.canvasViewDidBeginUsingTool(layer.canvas)
        layer.trackDrawing(.changed, at: inside)
        XCTAssertNil(session.toast)
        layer.trackDrawing(.ended, at: outside)
        XCTAssertEqual(session.toast, "换页请重新落笔")
        layer.cancelPencil()

        session.toast = nil
        layer.canvasViewDidBeginUsingTool(layer.canvas)
        layer.trackDrawing(.changed, at: outside)
        XCTAssertEqual(session.toast, "换页请重新落笔")
        session.toast = nil
        layer.trackDrawing(.changed, at: inside)
        layer.trackDrawing(.changed, at: outside)
        layer.trackDrawing(.ended, at: outside)
        XCTAssertNil(session.toast, "同一笔只提示一次")
        layer.cancelPencil()

        layer.canvasViewDidBeginUsingTool(layer.canvas)
        layer.trackDrawing(.cancelled, at: outside)
        XCTAssertNil(session.toast)
        XCTAssertFalse(layer.usingTool)
        XCTAssertFalse(layer.awaitingInk)
        XCTAssertTrue(session.record.cards.items.isEmpty)
    }

    private func components(_ color: UIColor, in traits: UITraitCollection) -> [CGFloat] {
        // PencilKit 返回扩展 sRGB，系统黑色可能是灰度色。统一分量后再比较。
        var r, g, b, a: CGFloat
        (r, g, b, a) = (0, 0, 0, 0)
        XCTAssertTrue(color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a))
        return [r, g, b, a]
    }

    private func blackStroke(_ kind: PKInkingTool.InkType, y: CGFloat) -> PKStroke {
        let points = (0...8).map { i in
            PKStrokePoint(location: CGPoint(x: 320 + 12 * CGFloat(i), y: y), timeOffset: Double(i) / 60,
                          size: CGSize(width: 12, height: 12), opacity: 1, force: 0.8, azimuth: 0, altitude: 1)
        }
        return PKStroke(ink: PKInk(kind, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now))
    }

    // 在白纸上合成笔迹，避免把透明背景的零值当成黑墨。
    private func darkestPixel(_ image: UIImage) throws -> UInt8 {
        let cg = try XCTUnwrap(image.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 32, bitsPerComponent: 8,
                                              bytesPerRow: 120, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 32)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.draw(cg, in: bounds)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return try XCTUnwrap(UnsafeBufferPointer(start: pixels, count: 120 * 32).min())
    }

    func testBlackPenAndPencilStayBlackOnPaperWhenReaderChangesAppearance() async throws {
        let drawing = PKDrawing(strokes: [blackStroke(.pencil, y: 420), blackStroke(.pen, y: 490)])
        let (reader, window, key) = try await openReader(initialInk: drawing)
        defer { reader.stop(); window.isHidden = true }
        let layer = try await canvas(reader, at: key)
        let saved = try await reader.session.store.loadInk(key)
        for style in [UIUserInterfaceStyle.light, .dark, .light] {
            window.overrideUserInterfaceStyle = style
            window.layoutIfNeeded()
            await Task.yield()
            XCTAssertEqual(reader.view.traitCollection.userInterfaceStyle, style)
            let traits = layer.canvas.traitCollection
            XCTAssertEqual(traits.userInterfaceStyle, .light, "PDF 的墨迹应按原纸面显示")
            XCTAssertEqual(layer.canvas.drawing.strokes.count, 2)
            for tool in [ReaderTool.pencil, .pen] {
                reader.session.tools.choose(tool)
                reader.session.tools.color = .black
                reader.refreshTools()
                let ink = try XCTUnwrap(layer.canvas.tool as? PKInkingTool)
                let displayed = PKInkingTool.convertColor(ink.color, from: .light, to: traits.userInterfaceStyle)
                XCTAssertEqual(components(displayed, in: traits), [0, 0, 0, 1], "\(tool) 的纸面颜色")
                let stroke = try XCTUnwrap(layer.canvas.drawing.strokes.first { $0.ink.inkType == ink.inkType })
                let restored = PKDrawing(strokes: [stroke])
                var image: UIImage?
                traits.performAsCurrent { image = restored.image(from: restored.bounds, scale: 2) }
                let gray = try darkestPixel(XCTUnwrap(image))
                print("INK_PAPER", style.rawValue, traits.userInterfaceStyle.rawValue, tool, gray)
                XCTAssertLessThan(gray, 180, "已保存的黑色笔画不能在白纸上消失")
            }
        }
        await reader.session.flush()
        let after = try await reader.session.store.loadInk(key)
        XCTAssertEqual(after?.drawingData, saved?.drawingData)
        XCTAssertEqual(after?.revision, 7)
    }

    func testBlackInkOnWhiteAttachmentRemainsVisibleInDarkMode() throws {
        for kind in [PKInkingTool.InkType.pencil, .pen] {
            let drawing = PKDrawing(strokes: [blackStroke(kind, y: 80)])
            for style in [UIUserInterfaceStyle.light, .dark] {
                var image: UIImage?
                UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                    image = InkPreview.thumbnail(of: drawing)
                }
                let gray = try darkestPixel(XCTUnwrap(image))
                print("INK_CARD", style.rawValue, kind, gray)
                XCTAssertLessThan(gray, 180, "手写副本是白底，黑墨应始终可见")
            }
        }
    }

    func testReturningToSelectionReleasesCanvasFocusBeforeViewUpdate() async throws {
        // 手指接触正文后，第一响应者可能是画布的子视图。
        final class ContactView: UIView {
            override var canBecomeFirstResponder: Bool { true }
        }
        let (reader, window, key) = try await openReader()
        let previous = window.windowScene?.keyWindow
        defer {
            reader.stop()
            window.isHidden = true
            previous?.makeKey()
        }
        window.makeKeyAndVisible()
        let layer = try await canvas(reader, at: key)
        let contact = ContactView(frame: layer.canvas.bounds)
        layer.canvas.addSubview(contact)
        for responder: UIView in [contact, layer.canvas] {
            reader.session.tools.choose(.pencil)
            XCTAssertTrue(layer.isUserInteractionEnabled)
            XCTAssertTrue(layer.canvas.isDrawingEnabled)
            reader.refreshTools()
            XCTAssertTrue(responder.becomeFirstResponder())
            reader.session.tools.choose(.pen)
            XCTAssertTrue(responder.isFirstResponder)
            XCTAssertTrue(layer.isUserInteractionEnabled)

            reader.session.tools.choose(.select)
            // 等 SwiftUI 刷新时再禁用，可能让响应链重入。
            XCTAssertFalse(layer.isUserInteractionEnabled)
            XCTAssertFalse(contact.isFirstResponder)
            XCTAssertFalse(layer.canvas.isFirstResponder)
            reader.refreshTools()
            XCTAssertFalse(layer.canvas.isDrawingEnabled)
        }
    }

    private func withDraftOutsidePDF(
        _ check: @MainActor (ReaderController, PageKey, UITextField) async throws -> Void
    ) async throws {
        let (reader, window, key) = try await openReader()
        let previous = window.windowScene?.keyWindow
        defer {
            reader.stop()
            window.isHidden = true
            previous?.makeKey()
        }
        window.makeKeyAndVisible()
        let draft = UITextField(frame: CGRect(x: 0, y: 0, width: 160, height: 44))
        reader.view.addSubview(draft)
        try await check(reader, key, draft)
    }

    func testReturningToSelectionKeepsFocusOutsidePDF() async throws {
        try await withDraftOutsidePDF { reader, _, draft in
            XCTAssertTrue(draft.becomeFirstResponder())
            reader.session.tools.choose(.select)
            reader.refreshTools()
            XCTAssertTrue(draft.isFirstResponder)
        }
    }

    func testReturningToSelectionWithActiveCanvasKeepsFocusOutsidePDF() async throws {
        try await withDraftOutsidePDF { reader, key, draft in
            // 等待 PDFKit 挂载并恢复可写画布，再让正文外的输入框获得焦点。
            let layer = try await canvas(reader, at: key)
            XCTAssertTrue(draft.becomeFirstResponder())
            XCTAssertTrue(draft.isFirstResponder)
            XCTAssertTrue(layer.isDescendant(of: reader.pdf))
            XCTAssertTrue(layer.isUserInteractionEnabled)
            XCTAssertTrue(layer.canvas.isDrawingEnabled)

            reader.session.tools.choose(.select)
            XCTAssertFalse(layer.isUserInteractionEnabled)
            XCTAssertFalse(layer.canvas.isDrawingEnabled)
            XCTAssertTrue(draft.isFirstResponder, "切换模式时不能结束正文外的编辑")

            reader.refreshTools()
            XCTAssertFalse(layer.isUserInteractionEnabled)
            XCTAssertFalse(layer.canvas.isDrawingEnabled)
            XCTAssertTrue(draft.isFirstResponder, "刷新阅读工具后仍应保留输入焦点")
        }
    }

    func testWritingCancelsPendingSelectionAndOnlyAcceptsPencilAcrossTools() async throws {
        let (reader, window, key) = try await openReader()
        defer { reader.stop(); window.isHidden = true }
        let session = reader.session
        let layer = try await canvas(reader, at: key)
        let page = try XCTUnwrap(layer.page)
        let text = try XCTUnwrap(page.string)
        let range = NSRange(try XCTUnwrap(text.range(of: "token")), in: text)
        let word = try XCTUnwrap(page.selection(for: range))
        let rect = reader.pdf.convert(word.bounds(for: page), from: page)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        XCTAssertTrue(reader.pdf.bounds.contains(point))
        let gestures = try XCTUnwrap(reader.pdf.gestureRecognizers).filter { $0.delegate === reader.selection }
        XCTAssertTrue(gestures.contains { $0 is UILongPressGestureRecognizer })
        XCTAssertTrue(gestures.contains { $0 is UITapGestureRecognizer })
        XCTAssertTrue(gestures.contains { $0 is PencilSelectionGesture })
        session.tools.choose(.select)
        reader.refreshTools()
        XCTAssertFalse(layer.canvas.isDrawingEnabled)
        XCTAssertTrue(gestures.allSatisfy(\.isEnabled))
        let token = UUID()
        reader.selection.sample(.began(token, point, 0, nil))
        XCTAssertNotNil(reader.selection.temporary)
        session.tools.choose(.pencil)
        reader.refreshTools()
        reader.selection.advance(token, time: 1000)
        reader.selection.sample(.ended(token, point))
        XCTAssertNil(reader.selection.temporary)
        XCTAssertEqual(session.tools.activity, .idle)

        for tool in [ReaderTool.pencil, .pen, .eraser] {
            session.tools.choose(tool)
            for color in InkColor.allCases {
                session.tools.color = color
                reader.refreshTools()
                XCTAssertTrue(layer.canvas.isDrawingEnabled)
                XCTAssertEqual(layer.canvas.drawingPolicy, .pencilOnly)
                XCTAssertFalse(layer.canvas.isScrollEnabled)
                XCTAssertFalse(gestures.contains(where: \.isEnabled))
                XCTAssertFalse(reader.selection.beginSelection(at: point))
                if tool == .eraser {
                    XCTAssertEqual((layer.canvas.tool as? PKEraserTool)?.eraserType, .vector)
                } else {
                    let inking = try XCTUnwrap(layer.canvas.tool as? PKInkingTool)
                    XCTAssertEqual(inking.inkType, tool == .pencil ? .pencil : .pen)
                    let actual = components(inking.color, in: layer.traitCollection)
                    let expected = components(color.uiColor, in: layer.traitCollection)
                    for (a, b) in zip(actual, expected) {
                        XCTAssertEqual(a, b, accuracy: 0.001, "\(tool) · \(color)")
                    }
                }
            }
        }
        session.beginLasso()
        XCTAssertFalse(layer.canvas.isDrawingEnabled)
        XCTAssertFalse(reader.selection.beginSelection(at: point))
        session.cancelAttachment()
        await session.flush()
        let stored = try await session.store.loadInk(key)
        XCTAssertEqual(stored?.revision, 7)
        XCTAssertTrue(session.record.cards.items.isEmpty)
        XCTAssertNil(session.activeCardID)
    }
}
