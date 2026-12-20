import XCTest
import PDFKit
@testable import VibeReading

@MainActor
extension XCTestCase {
    func testReader(in root: URL, pages: Int = 3, session customSession: ReaderSession? = nil) async throws -> ReaderController {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "demo.pdf")
        try SamplePDF.make(pages: pages).write(to: file)
        let session = customSession ?? ReaderSession(root: root.appending(path: "Books"))
        await session.load(file)
        let reader = ReaderController(session: session)
        session.controller = reader
        reader.loadViewIfNeeded()
        reader.view.frame = CGRect(x: 0, y: 0, width: 1000, height: 900)
        reader.open(try XCTUnwrap(session.book))
        reader.view.layoutIfNeeded()
        reader.refreshTools()
        return reader
    }
}
