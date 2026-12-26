import PDFKit
import XCTest
@testable import VibeReading

@MainActor
final class OrganizationSessionTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    func testRestoreCodeJumpAndSourceLocationNeverOrganize() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let book = try XCTUnwrap(session.book)
        let end = try XCTUnwrap(reader.pdf.document?.page(at: 1))
        reader.go(toPage: 1)
        try await waitForCurrentPage(end, in: reader)
        reader.captureState()
        XCTAssertNil(session.organization.latestChapter)
        let range = NSRange(location: 0, length: 3)
        let selection = try XCTUnwrap(end.selection(for: range))
        let anchor = TextAnchor(page: .init(bookID: book.id, index: 1), ranges: [range],
                                rects: selection.selectionsByLine().map { $0.bounds(for: end) },
                                quote: try XCTUnwrap(selection.string), needsReview: false)
        reader.go(toPage: 0)
        XCTAssertTrue(reader.locateCitation(anchor))
        try await waitForCurrentPage(end, in: reader)
        reader.captureState()
        XCTAssertNil(session.organization.latestChapter)
        reader.stop()
        session.savePosition(.init(pageIndex: 1, pagePoint: .init(x: 300, y: 780), fitRatio: 1))
        await session.flush()
        let restored = ReaderSession(root: root.appending(path: "Books"))
        await restored.restore()
        XCTAssertEqual(restored.page, 1)
        let controller = ReaderController(session: restored)
        defer { controller.stop() }
        controller.loadViewIfNeeded()
        controller.view.frame = reader.view.frame
        controller.open(try XCTUnwrap(restored.book))
        controller.view.layoutIfNeeded()
        controller.captureState()
        XCTAssertNil(restored.organization.latestChapter)
        let archive = try await restored.library.organizationArchive(for: book.id)
        XCTAssertTrue(archive.records.isEmpty)
    }

    func testChapterStaysAvailableAfterTurningPageAndReadOnlyCannotOrganize() async throws {
        let reader = try await testReader(in: root, pages: 5)
        defer { reader.stop() }
        let session = reader.session
        let chapter = try XCTUnwrap(session.chapter)
        let job = try XCTUnwrap(session.organize(chapter, manual: false))
        reader.go(toPage: 2)
        await job.value
        XCTAssertEqual(session.organization.status(for: chapter), .local)
        XCTAssertEqual(session.organization.latestChapter, chapter)
        XCTAssertEqual(session.organization.archive?.records.count, 1)
        session.readOnly = true
        XCTAssertNil(session.organize(try XCTUnwrap(session.chapter), manual: true))
        XCTAssertEqual(session.organization.latestChapter, chapter)
    }
}
