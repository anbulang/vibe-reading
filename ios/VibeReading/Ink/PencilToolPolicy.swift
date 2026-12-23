enum PenMode: String, Codable { case select, write }
enum PenActivity { case idle, drawing, selecting, lasso, editing, inactive }
enum ReaderTool: String, Codable { case select, pen, pencil, eraser, lasso }
enum InkColor: String, Codable, CaseIterable { case black, blue, red, green }

#if canImport(UIKit)
import UIKit
enum PencilPanel: Int, Identifiable { case color, ink, tools
    var id: Int { rawValue }
}
enum ToolEffect { case unchanged, choose(ReaderTool), panel(PencilPanel) }
struct ToolState {
    var color = InkColor.black
    var current = ReaderTool.select
    var previous: ReaderTool?
    var lastInk = ReaderTool.pencil
    var activity = PenActivity.idle
    var panel: PencilPanel?
    var mode: PenMode { current == .select ? .select : .write }
    var isInking: Bool { current == .pen || current == .pencil }

    mutating func choose(_ tool: ReaderTool) {
        guard current != tool else { return }
        panel = nil
        if current != .lasso { previous = current }
        current = tool
        if isInking { lastInk = tool }
    }

    mutating func doubleTap(_ action: UIPencilPreferredAction) {
        switch PencilToolPolicy.resolve(action, state: self) {
        case .unchanged: return
        case .choose(let tool): choose(tool)
        case .panel(let target): panel = panel == target ? nil : target
        }
    }
}
enum PencilToolPolicy {
    static func resolve(_ action: UIPencilPreferredAction, state: ToolState) -> ToolEffect {
        guard state.activity == .idle, state.current != .lasso else { return .unchanged }
        switch action {
        case .switchEraser:
            return .choose(state.current == .eraser ? state.previous ?? state.lastInk : .eraser)
        case .switchPrevious: return state.previous.map(ToolEffect.choose) ?? .unchanged
        case .showColorPalette: return state.isInking ? .panel(.color) : .unchanged
        case .showInkAttributes: return state.isInking ? .panel(.ink) : .unchanged
        case .showContextualPalette: return .panel(.tools)
        case .ignore, .runSystemShortcut: return .unchanged
        @unknown default: return .unchanged
        }
    }
}
#endif
