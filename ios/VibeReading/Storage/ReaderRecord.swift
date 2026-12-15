import Foundation
struct ReaderRecord: Codable, Sendable {
    var version = 1
    var revision: UInt64 = 0
    var position: ReadingPosition?
    var mode: PenMode = .select
    var color: InkColor = .black
    var inkTool: ReaderTool = .pencil
    var showsSidebar = false
    var isValid: Bool {
        version == 1 && revision < UInt64.max && (position?.isValid ?? true) && (inkTool == .pen || inkTool == .pencil)
    }
}
