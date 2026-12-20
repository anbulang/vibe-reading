import PDFKit
import PencilKit
import XCTest
@testable import VibeReading

@MainActor
final class WritingTouchGuardTests: XCTestCase {
    func testQuickSingleDragUsesTheWidthBeforeItsFirstMove() {
        var tools = ToolState()
        tools.choose(.pen)
        var finger = WritingTouchGuard.Contact(origin: .zero, beganAt: 0)
        finger.observe(radius: 29, tolerance: 3, movingAlone: false)
        finger.observe(radius: 43, tolerance: 3, movingAlone: true)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [finger], moved: true), .navigate)
        tools.activity = .drawing
        XCTAssertEqual(WritingTouchGuard.decision(tools, [finger], moved: true), .protect)
    }

    func testUnknownOrRestingContactDoesNotBypassPalmProtection() {
        var tools = ToolState()
        tools.choose(.pen)
        for radius in [CGFloat.zero, 3, .infinity, .nan] {
            var unknown = WritingTouchGuard.Contact(origin: .zero, beganAt: 0)
            unknown.observe(radius: radius, tolerance: 3, movingAlone: false)
            unknown.observe(radius: 42, tolerance: 3, movingAlone: true)
            XCTAssertEqual(WritingTouchGuard.decision(tools, [unknown], moved: true), .protect)
        }
        var resting = WritingTouchGuard.Contact(origin: .zero, beganAt: 0)
        resting.observe(radius: 26, tolerance: 2, movingAlone: false)
        resting.observe(radius: 41, tolerance: 2, movingAlone: false)
        resting.observe(radius: 26, tolerance: 2, movingAlone: true)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [resting], moved: true), .protect)
    }

    func testMovingFingerYieldsToPDFBeforeAChangeInContactArea() {
        var tools = ToolState()
        let finger = WritingTouchGuard.Contact(origin: .zero, beganAt: 12, width: .normal)
        let palm = WritingTouchGuard.Contact(origin: .zero, beganAt: 12, width: .wide)
        for tool in [ReaderTool.pencil, .pen, .eraser, .lasso] {
            tools.choose(tool)
            XCTAssertEqual(WritingTouchGuard.decision(tools, [finger], moved: false), .observe)
            XCTAssertEqual(WritingTouchGuard.decision(tools, [finger], moved: true), .navigate)
            XCTAssertEqual(WritingTouchGuard.decision(tools, [palm], moved: true), .protect)
        }
        for activity in [PenActivity.drawing, .lasso] {
            tools.activity = activity
            XCTAssertEqual(WritingTouchGuard.decision(tools, [finger], moved: true), .protect)
        }
    }

    func testTwoFingersCanPinchEvenIfThumbArrivesFirstOrLast() {
        var tools = ToolState()
        tools.choose(.pencil)
        let thumb = WritingTouchGuard.Contact(origin: .zero, beganAt: 10, width: .wide)
        let later = WritingTouchGuard.Contact(origin: .zero, beganAt: 10.12, width: .normal)
        let earlier = WritingTouchGuard.Contact(origin: .zero, beganAt: 9.9, width: .normal)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [thumb], moved: false), .observe)
        for contacts in [[thumb, later], [earlier, thumb], [later, earlier]] {
            XCTAssertEqual(WritingTouchGuard.decision(tools, contacts, moved: true), .navigate)
        }
        tools.activity = .drawing
        XCTAssertEqual(WritingTouchGuard.decision(tools, [thumb, later], moved: true), .protect)
        tools.activity = .lasso
        XCTAssertEqual(WritingTouchGuard.decision(tools, [thumb, later], moved: true), .protect)
    }

    func testRestingPalmStillProtectsPageWhenOtherContactsJoin() {
        var tools = ToolState()
        tools.choose(.pen)
        let palm = WritingTouchGuard.Contact(origin: .zero, beganAt: 10, width: .wide)
        let finger = WritingTouchGuard.Contact(origin: .zero, beganAt: 11, width: .normal)
        let edge = WritingTouchGuard.Contact(origin: .zero, beganAt: 10.01, width: .wide)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [palm], moved: true), .protect)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [palm, finger], moved: false), .protect)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [palm, edge], moved: false), .protect)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [palm, finger, edge], moved: true), .protect)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [finger], moved: false), .observe)
        tools.choose(.select)
        XCTAssertEqual(WritingTouchGuard.decision(tools, [palm], moved: true), .navigate)
    }

    func testBroadContactBeforePenUsesLowerRadiusBoundInWritingOnly() {
        var tools = ToolState()
        func protects(_ radius: CGFloat, _ tolerance: CGFloat = 0) -> Bool {
            var contact = WritingTouchGuard.Contact(origin: .zero, beganAt: 0)
            contact.observe(radius: radius, tolerance: tolerance, movingAlone: false)
            return WritingTouchGuard.decision(tools, [contact], moved: true) == .protect
        }
        XCTAssertFalse(protects(44))
        for tool in [ReaderTool.pencil, .pen, .eraser, .lasso] {
            tools.choose(tool)
            XCTAssertTrue(protects(39, 3))
            XCTAssertFalse(protects(39, 4))
            XCTAssertFalse(protects(31.86), "本机 XCUITest 普通拖动的实测半径")
            XCTAssertFalse(protects(12))
            XCTAssertFalse(protects(0))
            XCTAssertFalse(protects(.infinity))
        }
        tools.choose(.pencil)
        tools.activity = .drawing
        XCTAssertTrue(protects(10))
        tools.activity = .lasso
        XCTAssertTrue(protects(0))
        tools.activity = .idle
        XCTAssertFalse(protects(10))
        tools.choose(.select)
        XCTAssertFalse(protects(44))
    }

    func testGuardIsScopedToWritingAndCannotPreventPencilOrControls() async throws {
        let reader = try await testReader(in: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { reader.stop() }
        let pdf = reader.pdf
        let guardGesture = try XCTUnwrap(pdf.gestureRecognizers?.compactMap { $0 as? WritingTouchGuard }.first)
        XCTAssertFalse(guardGesture.isEnabled)
        reader.session.tools.choose(.pencil)
        reader.refreshTools()
        reader.refreshTools()
        XCTAssertEqual(pdf.gestureRecognizers?.filter { $0 is WritingTouchGuard }.count, 1)
        XCTAssertTrue(guardGesture.isEnabled)
        XCTAssertEqual(guardGesture.allowedTouchTypes, [NSNumber(value: UITouch.TouchType.direct.rawValue)])
        XCTAssertFalse(guardGesture.cancelsTouchesInView)
        let canvas = PKCanvasView()
        pdf.addSubview(canvas)
        XCTAssertFalse(guardGesture.canPrevent(canvas.drawingGestureRecognizer))
        let outside = UIPanGestureRecognizer()
        reader.view.addGestureRecognizer(outside)
        XCTAssertFalse(guardGesture.canPrevent(outside))
        for gesture in [UIPanGestureRecognizer(), UIPinchGestureRecognizer(), UITapGestureRecognizer()] as [UIGestureRecognizer] {
            pdf.addGestureRecognizer(gesture)
            XCTAssertTrue(guardGesture.canPrevent(gesture))
            pdf.removeGestureRecognizer(gesture)
        }
        reader.session.tools.choose(.select)
        reader.refreshTools()
        XCTAssertFalse(guardGesture.isEnabled)
        XCTAssertEqual(reader.session.tools.activity, .idle)
        XCTAssertTrue(reader.session.record.cards.items.isEmpty)
    }
}
