import Foundation
struct PageKey: Codable, Hashable, Sendable {
    let bookID: String
    let index: Int
}
struct InkPage: Codable, Sendable {
    let revision: UInt64
    let geometry: PageGeometry
    let drawingData: Data
}
@MainActor final class InkSession {
    private var tokens: [PageKey: UUID] = [:]
    private var pages: [PageKey: InkPage] = [:]

    func attach(_ key: PageKey) -> UUID {
        let token = UUID()
        tokens[key] = token
        return token
    }

    @discardableResult
    func accept(_ page: InkPage, for key: PageKey, token: UUID) -> Bool {
        guard tokens[key] == token, page.geometry.valid,
              page.revision > (pages[key]?.revision ?? 0) else { return false }
        pages[key] = page
        return true
    }

    func snapshot(_ key: PageKey) -> InkPage? { pages[key] }
}
