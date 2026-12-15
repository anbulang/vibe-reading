import XCTest
import UIKit
@testable import VibeReading

final class PencilToolPolicyTests: XCTestCase {
    func testEraserRoundTripRestoresBluePencil() {
        var tools = ToolState()
        tools.choose(.pencil)
        tools.color = .blue
        tools.doubleTap(.switchEraser)
        XCTAssertEqual(tools.current, .eraser)
        tools.doubleTap(.switchEraser)
        XCTAssertEqual(tools.current, .pencil)
        XCTAssertEqual(tools.color, .blue)
    }

    func testPreviousReturnsToSelection() {
        var tools = ToolState()
        tools.doubleTap(.switchPrevious)
        XCTAssertEqual(tools.current, .select)
        tools.choose(.pen)
        tools.doubleTap(.switchPrevious)
        XCTAssertEqual(tools.current, .select)
        tools.doubleTap(.switchPrevious)
        XCTAssertEqual(tools.current, .pen)
    }

    func testBusyOrDisabledDoesNothing() {
        var tools = ToolState()
        tools.choose(.pencil)
        for busy in [PenActivity.drawing, .selecting, .lasso, .editing, .inactive] {
            tools.activity = busy
            tools.doubleTap(.switchEraser)
            XCTAssertEqual(tools.current,.pencil)
        }
        tools.activity = .idle
        tools.doubleTap(.ignore)
        tools.doubleTap(.runSystemShortcut)
        XCTAssertEqual(tools.current,.pencil)
    }

    func testPaletteOnlyTogglesOnePanel() {
        var tools = ToolState()
        tools.choose(.pencil)
        tools.doubleTap(.showColorPalette)
        XCTAssertEqual(tools.panel, .color)
        tools.doubleTap(.showInkAttributes)
        XCTAssertEqual(tools.panel, .ink)
        tools.doubleTap(.showInkAttributes)
        XCTAssertNil(tools.panel)
        tools.doubleTap(.showContextualPalette)
        XCTAssertEqual(tools.panel, .tools)
    }
}
