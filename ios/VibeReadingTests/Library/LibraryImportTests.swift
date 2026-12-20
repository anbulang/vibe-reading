import PDFKit
import XCTest
@testable import VibeReading

final class LibraryImportTests: LibraryTestCase {
    private let fm = FileManager.default

    private func copy(_ source: URL, named name: String) throws -> URL {
        let directory = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: name + ".pdf")
        try fm.copyItem(at: source, to: file)
        return file
    }

    func testImportAddsOnlyNewBooksWithoutChangingTheReaderOrExistingMetadata() async throws {
        let library = BookLibrary(root: root)
        let source = try sample("原始文件", pages: 4)
        let old = try await library.importPDF(from: source)
        let notes = try writeRecord(for: old, pageIndex: 2)
        var draft = ChapterDraft(book: old)
        try draft.apply(.split(title: "手动分章", firstPage: 2), at: 0)
        _ = try await library.saveChapters(draft, for: old)
        let directory = old.url.deletingLastPathComponent()
        let chapters = directory.appending(path: "chapters.json")
        let savedChapters = try Data(contentsOf: chapters)
        let ink = directory.appending(path: "ink/2.plist")
        try fm.createDirectory(at: ink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("笔迹".utf8).write(to: ink)
        let active = try await library.importPDF(from: sample("正在读", pages: 5))
        let original = try await library.shelf()
        let renamed = try await library.rename(original[1], to: "读本")
        _ = try await library.setPinned(true, for: renamed[1])
        let catalog = try await library.catalog()
        let group = LibraryGroup(name: "课程")
        let before = try await library.updateGroups(.membership(old.id, [group.id], adding: [group]), from: catalog)
        let namesake = try sample("读本", pages: 7)
        let renamedFile = try copy(source, named: "下载副本")
        let sameBatch = try copy(namesake, named: "读本副本")
        let files = [renamedFile, namesake, sameBatch, active.url]
        let originals = try files.map { try Data(contentsOf: $0) }
        let report = await library.importPDFs(files)
        let restart = BookLibrary(root: root)
        let after = try await restart.catalog()
        let current = try await restart.current()
        XCTAssertEqual(current?.id, active.id)
        XCTAssertEqual(after.books.prefix(2), before.books[...])
        XCTAssertEqual(after.groups, before.groups)
        XCTAssertEqual(after.books.map(\.title), ["正在读", "读本", "读本"])
        let added = try XCTUnwrap(after.books.last)
        XCTAssertNotEqual(added.id, old.id)
        XCTAssertEqual(added.pageCount, 7)
        XCTAssertNotNil(added.importedAt)
        XCTAssertNotNil(added.sourceVersion)
        XCTAssertNotNil(added.entryID)
        XCTAssertFalse(added.isPinned)
        XCTAssertTrue(after.groups(for: added.id).isEmpty)
        XCTAssertEqual(report.entries.map(\.outcome), [.skipped(before.books[1], .inLibrary), .imported(added),
                                                       .skipped(added, .inBatch), .skipped(before.books[0], .inLibrary)])
        XCTAssertEqual(try Data(contentsOf: chapters), savedChapters)
        XCTAssertEqual(try Data(contentsOf: ink), Data("笔迹".utf8))
        XCTAssertEqual(try Data(contentsOf: recordURL(old)), notes)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, originals)
    }

    func testEmptyLibraryStaysWithoutACurrentBookAndFirstOpenSetsIt() async throws {
        let files = try [sample("甲", pages: 2), sample("乙", pages: 4)]
        let bytes = try files.map { try Data(contentsOf: $0) }
        let start = Date.now
        _ = await BookLibrary(root: root).importPDFs(files)
        let restart = BookLibrary(root: root)
        let current = try await restart.current()
        XCTAssertNil(current)
        let books = try await restart.shelf()
        XCTAssertEqual(books.map(\.title), ["甲", "乙"])
        for (index, book) in books.enumerated() {
            let directory = root.appending(path: book.id)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: directory.path), ["source.pdf"])
            XCTAssertEqual(try Data(contentsOf: directory.appending(path: "source.pdf")), bytes[index])
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(book.importedAt), start)
        }
        let last = try XCTUnwrap(books.last)
        let opened = try await restart.open(id: last.id)
        XCTAssertEqual(opened.title, "乙")
        let restored = try await BookLibrary(root: root).current()
        XCTAssertEqual(restored?.id, opened.id)
    }

    func testDuplicatesOnlyNeverWriteTheIndexOrInstallOverAnUnavailableCopy() async throws {
        let library = BookLibrary(root: root)
        let a = try sample("缺失", pages: 2)
        let b = try sample("错位", pages: 3)
        let c = try sample("保留", pages: 4)
        let missing = try await library.importPDF(from: a)
        let replaced = try await library.importPDF(from: b)
        _ = try await library.importPDF(from: c)
        let books = try await library.shelf()
        let index = try Data(contentsOf: marker)
        try fm.moveItem(at: missing.url, to: folder.appending(path: "移出的副本"))
        let wrong = try Data(contentsOf: c)
        try wrong.write(to: replaced.url, options: .atomic)
        let result = await library.importPDFs([a, b, c, c])
        XCTAssertEqual(result.entries.map(\.outcome), [.skipped(books[2], .unavailable), .skipped(books[1], .unavailable),
                                                       .skipped(books[0], .inLibrary), .skipped(books[0], .inLibrary)])
        XCTAssertEqual(try Data(contentsOf: marker), index)
        XCTAssertFalse(fm.fileExists(atPath: missing.url.path))
        XCTAssertEqual(try Data(contentsOf: replaced.url), wrong)
        let repaired = try await library.importPDF(from: a)
        XCTAssertEqual(repaired.id, missing.id)
        XCTAssertEqual(try Data(contentsOf: missing.url), try Data(contentsOf: a))
    }

    func testLegacyUnindexedBookIsNotDuplicatedOrRetitledWhenAddingNewBook() async throws {
        let library = BookLibrary(root: root)
        let file = try sample("旧名", pages: 3, title: "书中标题")
        let old = try await library.importPDF(from: file)
        let current = try await library.importPDF(from: sample("当前", pages: 4))
        let legacy = try JSONSerialization.data(withJSONObject: ["id": current.id, "title": current.title])
        try legacy.write(to: marker, options: .atomic)
        let before = try await library.shelf()
        let duplicate = try copy(file, named: "改名")
        let new = try sample("新书", pages: 6)
        let result = await library.importPDFs([duplicate, new])
        let books = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(result.entries.first?.outcome, .skipped(before[1], .inLibrary))
        XCTAssertEqual(books.map(\.title), ["当前", "书中标题", "新书"])
        XCTAssertEqual(books.filter { $0.id == old.id }.count, 1)
        let reference = try await library.current()
        XCTAssertEqual(reference?.id, current.id)
    }

    func testFailedIndexWriteRemovesOnlyNewCopyAndLeavesNoPhantomBooks() async throws {
        let library = BookLibrary(root: root)
        let kept = try await library.importPDF(from: sample("继续读", pages: 2))
        let before = try Data(contentsOf: marker)
        let source = try sample("新书", pages: 5)
        let original = try Data(contentsOf: source)
        let existing = root.appending(path: try BookLibrary.digest(source))
        try fm.createDirectory(at: existing, withIntermediateDirectories: false)
        let notes = existing.appending(path: "reader.json")
        try Data("历史记录".utf8).write(to: notes)
        let failed = BookLibrary(root: root, writeCurrent: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        let result = await failed.importPDFs([source, try sample("另一册", pages: 3)])
        XCTAssertEqual(result.entries.map(\.outcome), [.failed(.outOfSpace), .failed(.outOfSpace)])
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertEqual(try Data(contentsOf: notes), Data("历史记录".utf8))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: existing.path), ["reader.json"])
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: root.path)), [kept.id, "current.json", existing.lastPathComponent])
        let after = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(after.map(\.id), [kept.id])
    }

    func testUnsafeFolderAndBadIndexNeverOverwriteForeignFilesOrRecords() async throws {
        let library = BookLibrary(root: root)
        let kept = try await library.importPDF(from: sample("现有", pages: 3))
        let file = try sample("链接", pages: 4)
        let external = folder.appending(path: "书库外", directoryHint: .isDirectory)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        let linked = root.appending(path: try BookLibrary.digest(file))
        try fm.createSymbolicLink(at: linked, withDestinationURL: external)
        let valid = try sample("正常", pages: 8)
        let result = await library.importPDFs([file, valid])
        XCTAssertEqual(result.entries.first?.outcome, .failed(.library))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: external.path).isEmpty)
        let after = try await library.shelf()
        XCTAssertEqual(after.map(\.title), ["现有", "正常"])
        let broken = Data("损坏书单".utf8)
        try broken.write(to: marker, options: .atomic)
        let before = try fm.contentsOfDirectory(atPath: root.path).sorted()
        let blocked = await library.importPDFs([try sample("不应写入", pages: 6)])
        XCTAssertEqual(blocked.entries.first?.outcome, .failed(.library))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).sorted(), before)
        XCTAssertEqual(try Data(contentsOf: marker), broken)
        XCTAssertTrue(fm.fileExists(atPath: kept.url.path))
    }
}
