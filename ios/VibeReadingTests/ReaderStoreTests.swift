import XCTest
import PencilKit
@testable import VibeReading

enum DrawingSample {
    static let geometry = PageGeometry(canvasToPage: .identity, crop: CGRect(x:0, y:0, width:612, height:792), rotation:0)
    static let samples: [(CGFloat, CGFloat, CGFloat)] = [(0.15,1.52,0.1), (0.33,1.02,0.74), (0.87,0.46,3.72), (0.56,0.37,5.17)]

    static func stroke(x: CGFloat = 30, y: CGFloat = 70, estimated: Bool = false) -> PKStroke {
        let points = samples.enumerated().map { i, s in
            PKStrokePoint(location: CGPoint(x: x + CGFloat(i * 20), y: y), timeOffset: Double(i) * 0.05,
                          size: CGSize(width: 4, height: 4), opacity: 0.7, force: estimated ? 0.2 : s.0,
                          azimuth: s.2, altitude: s.1)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: PKInk(.pencil, color: .blue), path: path)
    }

    static func make(_ revision: UInt64, empty: Bool = false, estimated: Bool = false) -> InkPage {
        let drawing = PKDrawing(strokes: empty ? [] : [stroke(estimated: estimated)])
        return InkPage(revision: revision, geometry: geometry, drawingData: drawing.dataRepresentation())
    }
}

@MainActor
final class ReaderStoreTests: XCTestCase {
    let key = PageKey(bookID:"A", index: 48)
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        for id in [key.bookID, "first"] {
            try FileManager.default.createDirectory(at: root.appending(path: id), withIntermediateDirectories: true)
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testOldWriteCannotWin() async throws {
        let newer = DrawingSample.make(4)
        let store = ReaderStore(root: root)
        let accepted = try await store.saveInk(newer, for: key)
        let stale = try await store.saveInk(DrawingSample.make(3), for: key)
        let disk = try await ReaderStore(root: root).loadInk(key)
        XCTAssertTrue(accepted)
        XCTAssertFalse(stale)
        XCTAssertEqual(disk?.revision, 4)
        XCTAssertEqual(disk?.drawingData, newer.drawingData)
    }

    func testEmptyDrawingAfterErase() async throws {
        let store = ReaderStore(root: root)
        _ = try await store.saveInk(DrawingSample.make(1), for: key)
        _ = try await store.saveInk(DrawingSample.make(2, empty:true), for: key)
        let page = try await ReaderStore(root:root).loadInk(key)
        XCTAssertEqual(try PKDrawing(data: XCTUnwrap(page).drawingData).strokes.count, 0)
    }

    func testFailedWriteAndRetry() async throws {
        let good = ReaderStore(root:root)
        _ = try await good.saveInk(DrawingSample.make(1), for:key)
        let marker = root.appendingPathComponent("once")
        let store = ReaderStore(root:root) { data, file in
            if !FileManager.default.fileExists(atPath: marker.path) {
                try Data().write(to:marker)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try data.write(to:file,options:.atomic)
        }
        do { _ = try await store.saveInk(DrawingSample.make(2), for:key); XCTFail("必须报告写入失败") }
        catch { }
        let pending = await store.hasPending
        XCTAssertTrue(pending)
        let original = try await good.loadInk(key)
        XCTAssertEqual(original?.revision,1)
        try await store.retryPending()
        let saved = try await good.loadInk(key)
        XCTAssertEqual(saved?.revision,2)
        let dirty = await store.hasPending
        XCTAssertFalse(dirty)
    }

    func testInvalidAttachmentOrForeignCardKeepsEntireRecordReadOnly() async throws {
        let reader = try await testReader(in: root)
        defer { reader.stop() }
        let book = try XCTUnwrap(reader.session.book)
        let located = book.url.deletingLastPathComponent().appending(path: "reader.json")
        let books = root.appending(path: "Books")
        await reader.session.flush()
        let valid = try LassoSample.attachment(book: book.id)
        let damaged = InkAttachment(page: valid.page, region: valid.region, geometry: valid.geometry,
                                    drawingData: Data([0x01, 0x02, 0xff]))
        let empty = InkAttachment(page: valid.page, region: valid.region, geometry: valid.geometry,
                                  drawingData: PKDrawing().dataRepresentation())
        for copy in [damaged, empty, try LassoSample.attachment(book: "another-book")] {
            var record = ReaderRecord()
            record.revision = 8
            let id = record.cards.upsert(CardSample.anchor(page: 0, book: copy.page.bookID), action: .mark(.blue))
            record.cards.update(id) {
                $0.attachments = [copy]
                $0.conversation.draft = "保留这段草稿"
            }
            let badFile = try JSONEncoder().encode(record)
            try badFile.write(to: located, options: .atomic)
            let reopened = ReaderSession(root: books)
            await reopened.restore()
            XCTAssertTrue(reopened.readOnly)
            XCTAssertNotNil(reopened.message)
            XCTAssertTrue(reopened.record.cards.items.isEmpty)
            var replacement = ReaderRecord()
            replacement.revision = 9
            do {
                _ = try await reopened.store.saveRecord(replacement, for: book.id)
                XCTFail("损坏或来自其他书的记录不可被覆盖")
            } catch { }
            XCTAssertEqual(try Data(contentsOf: located), badFile)
        }
    }

    func testDamagedDataNeverOverwritten() async throws {
        let folder = root.appendingPathComponent(key.bookID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("reader.json")
        let store = ReaderStore(root:root)
        var record = ReaderRecord()
        record.revision = 5
        var unknown = record
        unknown.version = 999
        for bad in [Data([0,1,3]), try JSONEncoder().encode(unknown)] {
            try bad.write(to:file)
            do { _ = try await store.saveRecord(record, for:key.bookID); XCTFail("不能覆盖损坏数据") }
            catch { }
            XCTAssertEqual(try Data(contentsOf:file),bad)
        }
    }

    func testRejectsOtherBookAndInvalidPath() async throws {
        let store = ReaderStore(root:root)
        var record = ReaderRecord()
        record.revision = 2
        _ = try await store.saveRecord(record,for:"first")
        record.revision = 1
        let accepted = try await store.saveRecord(record,for:"first")
        XCTAssertFalse(accepted)
        let other = try await store.loadRecord("second")
        XCTAssertNil(other)
        do { _ = try await store.saveRecord(record,for:"../bad"); XCTFail("拒绝非法目录") }
        catch { }
    }
}
