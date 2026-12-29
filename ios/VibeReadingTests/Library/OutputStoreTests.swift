import XCTest
@testable import VibeReading

class OutputFixture: LibraryTestCase {
    func prepare(_ library: BookLibrary, name: String = "自制讲解", count: Int = 4) async throws -> (Book, OutputScope) {
        let book = try await library.importPDF(from: sample(name, pages: count))
        var draft = ChapterDraft(book: book)
        try draft.apply(.update(title: "窗口", firstPage: 1), at: 0)
        let updated = try await library.saveChapters(draft, for: book)
        let scope = try await organize(updated, in: library)
        return (updated, scope)
    }

    func organize(_ book: Book, index: Int = 0, in library: BookLibrary) async throws -> OutputScope {
        let chapter = book.chapters[index]
        let source = ChapterOutline.Source(title: chapter.title, pages: chapter.pages, startOffset: 0,
                                           endOffset: nil, heading: nil, depth: 0, needsReview: true)
        let local = ChapterMaterials(bookID: book.id, chapter: chapter.title, pages: chapter.pages,
                                     chapterVerified: true, sections: [.init(source: source)])
        var archive = try await library.organizationArchive(for: book.id)
        _ = archive.begin(local, version: UUID().uuidString, for: book, automatic: false, send: false)
        try await library.saveOrganization(archive, for: book)
        return OutputScope(bookID: book.id, entryID: archive.origin.entryID, pages: chapter.pages)
    }

    func expectStale(_ archive: OutputArchive, _ library: BookLibrary,
                     file: StaticString = #filePath, line: UInt = #line) async throws {
        do {
            _ = try await library.saveOutput(archive)
            XCTFail("不应覆盖已变更的书目或历史", file: file, line: line)
        } catch OutputStoreError.outdated { }
    }
}

final class OutputStoreTests: OutputFixture {
    func testDeletionWarnsAndRemovesLocalLecturesAndMediaOnly() async throws {
        for kind in ["讲解草稿", "历次讲解", "录音", "录屏", "原始 PDF 不受影响", "无法撤销"] {
            XCTAssertTrue(LibraryDeletionReview.warning.contains(kind), kind)
        }
        let library = BookLibrary(root: root)
        let (_, scope) = try await prepare(library)
        let source = folder.appending(path: "自制讲解.pdf")
        let original = try Data(contentsOf: source)
        var editor = OutputEditor(archive: .init(scope: scope))
        let clip = OutputClip(kind: .screen, start: 0, duration: 42)
        let media = try await library.outputMediaURL(for: scope, clip: clip, creating: true)
        try Data([42]).write(to: media)
        editor.append(clip)
        _ = editor.finish(at: 100)
        _ = try await library.saveOutput(editor.archive)
        let shelf = try await library.shelf()
        _ = try await library.delete(try XCTUnwrap(shelf.first))
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testColdOpenAndReimportRejectStaleSave() async throws {
        let library = BookLibrary(root: root)
        let (book, scope) = try await prepare(library)
        let record = try writeRecord(for: book, pageIndex: 1)
        var editor = OutputEditor(archive: try await library.loadOutput(scope))
        editor.type("窗口长度", at: 3)
        let old = editor.archive
        let saved = try await library.saveOutput(old)
        let loaded = try await BookLibrary(root: root).loadOutput(scope)
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(try Data(contentsOf: recordURL(book)), record)
        try await expectStale(old, library)
        let shelf = try await library.shelf()
        _ = try await library.delete(try XCTUnwrap(shelf.first))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.url.deletingLastPathComponent().path))
        let next = try await library.importPDF(from: folder.appending(path: "自制讲解.pdf"))
        let fresh = try await organize(next, in: library)
        XCTAssertNotEqual(fresh.entryID, scope.entryID)
        try await expectStale(old, library)
        let blank = try await library.loadOutput(fresh)
        XCTAssertNil(blank.draft)
    }

    func testHomeCountsChaptersAndKeepsDraftFirst() async throws {
        let library = BookLibrary(root: root)
        let (_, a) = try await prepare(library)
        var first = OutputEditor(archive: .init(scope: a))
        first.type("我还在讲", at: 1)
        _ = try await library.saveOutput(first.archive)
        let one = try await library.outputHome()
        XCTAssertEqual(one.single, a.route)
        let (next, b) = try await prepare(library, count: 5)
        var second = OutputEditor(archive: .init(scope: b))
        second.type("独立讲解", at: 2)
        second.finish(at: 3)
        let firstSave = try await library.saveOutput(second.archive)
        second.persisted(firstSave.revision)
        second.begin(.supplement)
        second.type("补充", at: 4)
        second.finish(at: 5)
        _ = try await library.saveOutput(second.archive)
        _ = try await organize(next, in: library)
        let before = try Data(contentsOf: marker)
        let home = try await library.outputHome()
        XCTAssertNil(home.single)
        XCTAssertEqual(home.continuation?.route, a.route)
        XCTAssertEqual(home.recent?.route, b.route)
        XCTAssertEqual(home.rows.count, 2)
        XCTAssertEqual(Set(home.rows.map(\.bookTitle)).count, 2)
        XCTAssertEqual(home.recent?.preview, "补充")
        XCTAssertEqual(try Data(contentsOf: marker), before)
    }

    func testSplitResumesOnlyOriginalDraftAndRetainsOldCompletedVersion() async throws {
        let library = BookLibrary(root: root)
        let (book, scope) = try await prepare(library)
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.type("旧范围", at: 0)
        let saved = try await library.saveOutput(editor.archive)
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "段二", firstPage: 3), at: 0)
        let split = try await library.saveChapters(draft, for: book)
        _ = try await organize(split, in: library)
        let home = try await library.outputHome()
        XCTAssertEqual(home.continuation?.route, scope.route)
        XCTAssertTrue(home.continuation?.legacy == true)
        var reopened = OutputEditor(archive: try await library.loadOutput(scope))
        reopened.type("旧范围续讲", at: 1)
        let completed = try XCTUnwrap(reopened.finish(at: 2))
        XCTAssertEqual(saved.draft?.id, completed.id)
        let sealed = try await library.saveOutput(reopened.archive)
        var invalid = OutputEditor(archive: sealed)
        invalid.begin(.retell)
        invalid.type("错误的新讲解", at: 1)
        try await expectStale(invalid.archive, library)
        var changed = sealed
        changed.completed[0].view.mode = .free
        try await expectStale(changed, library)
        let final = try await library.loadOutput(scope)
        XCTAssertEqual(final.completed, [completed])
    }

    func testFailedSavePreservesOriginalAndRetryRejectsCorruptionAndLinks() async throws {
        let library = BookLibrary(root: root)
        let (book, scope) = try await prepare(library)
        var editor = OutputEditor(archive: .init(scope: scope))
        editor.type("第一次", at: 3)
        let original = try await library.saveOutput(editor.archive)
        editor.persisted(original.revision)
        editor.type("第二次", at: 5)
        editor.reference(.init(cardID: UUID(), version: "v1"), at: 7)
        let failing = BookLibrary(root: root, writeOutput: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do { _ = try await failing.saveOutput(editor.archive); XCTFail() }
        catch let e as CocoaError { XCTAssertEqual(e.code, .fileWriteOutOfSpace) }
        let before = try await library.loadOutput(scope)
        XCTAssertEqual(before, original)
        let current = try await library.saveOutput(editor.archive)
        XCTAssertEqual(current.draft?.board.text, "第二次")
        let file = book.url.deletingLastPathComponent().appending(path: "Output/0-4/lesson.plist")
        let broken = Data([0xFF])
        try broken.write(to: file)
        do { _ = try await library.saveOutput(current); XCTFail() } catch {}
        XCTAssertEqual(try Data(contentsOf: file), broken)
        try FileManager.default.removeItem(at: file)
        let target = folder.appending(path: "外部记录")
        try broken.write(to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        do { _ = try await library.saveOutput(.init(scope: scope)); XCTFail() } catch {}
        XCTAssertEqual(try Data(contentsOf: target), broken)
    }

    func testOnlyCommittedMediaCanBeReferencedAndDiscardRemovesOnlyNewSegment() async throws {
        let library = BookLibrary(root: root)
        let (_, scope) = try await prepare(library)
        var editor = OutputEditor(archive: .init(scope: scope))
        let a = OutputClip(kind: .audio, start: 0, duration: 1800)
        editor.append(a)
        do { _ = try await library.saveOutput(editor.archive); XCTFail() }
        catch OutputStoreError.missingClip {}
        let original = try await library.outputMediaURL(for: scope, clip: a, creating: true)
        try Data([1]).write(to: original)
        editor.finish(at: 2000)
        editor.persisted(try await library.saveOutput(editor.archive).revision)
        editor.begin(.supplement)
        let b = OutputClip(kind: .silentScreen, start: 100, duration: 500)
        let extra = try await library.outputMediaURL(for: scope, clip: b, creating: true)
        try Data([2]).write(to: extra)
        editor.append(b)
        editor.persisted(try await library.saveOutput(editor.archive).revision)
        editor.discard()
        let last = try await library.saveOutput(editor.archive)
        XCTAssertNil(last.draft)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extra.path))
        try FileManager.default.removeItem(at: original)
        let recovered = try await library.loadOutput(scope)
        XCTAssertEqual(recovered.completed.first?.clips, [a])
        do { _ = try await library.outputMediaURL(for: scope, clip: a); XCTFail() }
        catch OutputStoreError.missingClip {}
    }
}
