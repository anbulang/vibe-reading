import XCTest
import PDFKit
@testable import VibeReading

@MainActor
extension XCTestCase {
    /// 跨页定位后，页面几何先稳定，PDFKit 随后才更新 currentPage 并发送翻页通知。
    func waitForCurrentPage(_ page: PDFPage, in reader: ReaderController) async throws {
        let document = try XCTUnwrap(reader.pdf.document)
        let index = document.index(for: page)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while (reader.pdf.currentPage !== page || reader.session.page != index), .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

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
