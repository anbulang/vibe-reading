import PDFKit
import Synchronization
import XCTest
@testable import VibeReading

final class LibraryImportTests: LibraryTestCase {
    private let fm = FileManager.default

    func testAddPDFUsesTheChosenActionEvenForOneFile() {
        let file = folder.appending(path: "待阅读.pdf")
        let other = folder.appending(path: "待整理.pdf")
        XCTAssertFalse(LibraryPDFAction.open.allowsMultipleSelection)
        XCTAssertTrue(LibraryPDFAction.batch.allowsMultipleSelection)
        XCTAssertEqual(LibraryPDFAction.open.selection([file]), .open(file))
        XCTAssertEqual(LibraryPDFAction.batch.selection([file]), .batch([file]))
        XCTAssertEqual(LibraryPDFAction.batch.selection([file, other, file]), .batch([file, other, file]))
        XCTAssertNil(LibraryPDFAction.batch.selection([]))
        XCTAssertNil(LibraryPDFAction.open.selection([]))
        XCTAssertNil(LibraryPDFAction.open.selection([file, other]))
    }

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

    func testBlankTitleAndMissingCopyPreserveIdentityAndMembershipWhenImporting() async throws {
        let library = BookLibrary(root: root)
        let source = try sample("旧书", pages: 3)
        let old = try await library.importPDF(from: source)
        let notes = try writeRecord(for: old, pageIndex: 2)
        let current = try await library.importPDF(from: sample("当前", pages: 4))
        let books = try await library.shelf()
        _ = try await library.setPinned(true, for: books[1])
        let group = LibraryGroup(name: "保留")
        let catalog = try await library.catalog()
        let before = try await library.updateGroups(.membership(old.id, [group.id], adding: [group]), from: catalog)

        try fm.moveItem(at: old.url, to: folder.appending(path: "移出的副本"))
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any])
        var recent = try XCTUnwrap(index["recent"] as? [[String: Any]])
        recent[1]["title"] = ""
        recent[0]["title"] = "  \n "
        index["recent"] = recent
        try JSONSerialization.data(withJSONObject: index).write(to: marker, options: .atomic)

        let report = await library.importPDFs([try sample("新书", pages: 5), source])
        let restart = BookLibrary(root: root)
        let after = try await restart.catalog()
        XCTAssertEqual(report.imported.map(\.fileName), ["新书.pdf"])
        XCTAssertEqual(after.books.map(\.id).prefix(2), before.books.map(\.id)[...])
        XCTAssertEqual(after.books.first?.title, current.title)
        let kept = try XCTUnwrap(after.books.first { $0.id == old.id })
        XCTAssertFalse(kept.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertEqual(report.skipped.map(\.outcome), [.skipped(kept, .unavailable)])
        XCTAssertEqual(kept.entryID, before.books[1].entryID)
        XCTAssertEqual(kept.importedAt, before.books[1].importedAt)
        XCTAssertTrue(kept.isPinned)
        XCTAssertEqual(after.groups, before.groups)
        XCTAssertFalse(fm.fileExists(atPath: old.url.path))
        let restored = try await restart.current()
        XCTAssertEqual(restored?.id, current.id)
        _ = try await restart.importPDF(from: source)
        let repaired = try await restart.catalog()
        XCTAssertEqual(repaired.books.first?.entryID, before.books[1].entryID)
        XCTAssertEqual(repaired.groups, before.groups)
        XCTAssertEqual(try Data(contentsOf: recordURL(old)), notes)
    }

    func testUnopenedImportsFollowReadingHistoryInBothDirectionsUntilSuccessfullyOpened() async throws {
        let library = BookLibrary(root: root)
        _ = try await library.importPDF(from: sample("甲", pages: 2))
        _ = try await library.importPDF(from: sample("乙", pages: 3))
        let files = try [sample("丙", pages: 4), sample("丁", pages: 5), sample("戊", pages: 6)]
        _ = await library.importPDFs(files)
        let restart = BookLibrary(root: root)
        let all = try await restart.catalog()
        let oldestFirst = LibrarySort(.recent, reversed: true)
        XCTAssertEqual(all.visible(in: .all).map(\.title), ["乙", "甲", "丙", "丁", "戊"])
        XCTAssertEqual(all.visible(in: .all, sort: oldestFirst).map(\.title), ["甲", "乙", "丙", "丁", "戊"])
        _ = try await restart.setPinned(true, for: all.books[1])
        _ = try await restart.setPinned(true, for: all.books[3])
        let failing = BookLibrary(root: root, writeCurrent: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        do {
            _ = try await failing.open(id: all.books[2].id)
            XCTFail("写入书单失败时不应改变阅读历史")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }
        let pinned = try await restart.catalog()
        XCTAssertEqual(pinned.visible(in: .all, sort: oldestFirst).map(\.title), ["甲", "丁", "乙", "丙", "戊"])
        _ = try await restart.open(id: all.books[4].id)
        let opened = try await BookLibrary(root: root).catalog()
        XCTAssertEqual(opened.visible(in: .all).map(\.title), ["甲", "丁", "戊", "乙", "丙"])
        XCTAssertEqual(opened.visible(in: .all, sort: oldestFirst).map(\.title), ["甲", "丁", "乙", "戊", "丙"])
        _ = try await restart.importPDF(from: files[1])
        let direct = try await restart.catalog()
        XCTAssertEqual(direct.visible(in: .all).map(\.title), ["丁", "甲", "戊", "乙", "丙"])
        XCTAssertEqual(direct.visible(in: .all, sort: oldestFirst).map(\.title), ["甲", "丁", "乙", "戊", "丙"])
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

    func testMixedReportCountsEveryFileOnceAndExplainsSkippedFiles() async throws {
        let library = BookLibrary(root: root)
        let first = try sample("第一本", pages: 3)
        let old = try await library.importPDF(from: first)
        let added = try sample("第一本", pages: 8)
        let name = try copy(added, named: "同批副本")
        let invalid = folder.appending(path: "坏文件.pdf")
        try Data("这是无效内容".utf8).write(to: invalid)
        let end = try sample("第二本", pages: 2)
        let files = [old.url, invalid, added, name, end]
        let signals = Mutex([LibraryImportProgress]())
        let report = await library.importPDFs(files) { item in signals.withLock { $0.append(item) } }
        let progress = signals.withLock { $0 }
        XCTAssertEqual(progress.map(\.completed), [0, 1, 2, 3, 4])
        XCTAssertEqual(progress.map(\.total), [5, 5, 5, 5, 5])
        XCTAssertEqual(progress.map(\.fileName), ["source.pdf", "坏文件.pdf", "第一本.pdf", "同批副本.pdf", "第二本.pdf"])
        XCTAssertEqual(report.summary, "导入 2 本 · 跳过 2 份 · 失败 1 份")
        XCTAssertEqual(report.entries.map(\.id), [0, 1, 2, 3, 4])
        XCTAssertEqual(report.imported.map(\.id), [2, 4])
        XCTAssertEqual(report.skipped.map(\.id), [0, 3])
        XCTAssertEqual(report.failed.map(\.id), [1])
        XCTAssertTrue(report.unprocessed.isEmpty)
        let catalog = try await library.catalog()
        XCTAssertEqual(report.catalog, catalog)
        XCTAssertEqual(report.importedIDs, Set(catalog.books.dropFirst().map(\.id)))
        let oldCode = try XCTUnwrap(catalog.codes[old.id])
        let newCode = try XCTUnwrap(catalog.codes[catalog.books[1].id])
        XCTAssertNotEqual(oldCode, newCode)
        let details = report.entries.map(report.detail)
        XCTAssertTrue(details[0].contains("书库已有《第一本》"))
        XCTAssertTrue(details[0].contains(oldCode))
        XCTAssertTrue(details[1].contains("PDF"))
        XCTAssertTrue(details[2].contains(newCode))
        XCTAssertTrue(details[3].contains("本次导入"))
        XCTAssertTrue(details[3].contains(newCode))
        XCTAssertFalse(details.contains { $0.contains(folder.path) })
    }

    func testEncryptedMissingAndInvalidFilesDoNotBlockTheNextReadableFile() async throws {
        let library = BookLibrary(root: root)
        let file = try sample("可读", pages: 2)
        let document = try XCTUnwrap(PDFDocument(url: file))
        let protected = folder.appending(path: "加密.pdf")
        XCTAssertTrue(document.write(to: protected, withOptions: [
            .ownerPasswordOption: "owner", .userPasswordOption: "reader"
        ]))
        let missing = folder.appending(path: "找不到.pdf")
        let invalid = folder.appending(path: "空白文件.pdf")
        try Data().write(to: invalid)
        let report = await library.importPDFs([protected, missing, invalid, file])
        XCTAssertEqual(report.failed.map(\.outcome), [.failed(.protected), .failed(.unreadable), .failed(.unreadable)])
        XCTAssertEqual(report.imported.map(\.fileName), ["可读.pdf"])
        XCTAssertEqual(report.failed.map(\.fileName), ["加密.pdf", "找不到.pdf", "空白文件.pdf"])
        XCTAssertTrue(report.detail(for: report.entries[0]).contains("加密"))
        XCTAssertFalse(report.detail(for: report.entries[1]).contains(folder.path))
        let after = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(after.map(\.title), ["可读"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testFailedFileCanSucceedLaterInSameBatchAndOnlyThenCountsAsDuplicate() async throws {
        let first = try sample("尝试一次", pages: 3)
        let second = try copy(first, named: "后来成功")
        let third = try copy(first, named: "再来一次")
        let failOnce = Mutex(true)
        let library = BookLibrary(root: root, writeCurrent: { data, file in
            if failOnce.withLock({ first in defer { first = false }; return first }) {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try AtomicFiles.write(data, to: file)
        })
        let report = await library.importPDFs([first, second, third])
        let books = try await library.shelf()
        let added = try XCTUnwrap(books.first)
        XCTAssertEqual(books.map(\.title), ["后来成功"])
        XCTAssertEqual(report.entries.map(\.outcome), [.failed(.outOfSpace), .imported(added), .skipped(added, .inBatch)])
        XCTAssertTrue(report.detail(for: report.entries[0]).contains("空间"))
        let repeated = await library.importPDFs([first, second, third])
        XCTAssertEqual(repeated.summary, "导入 0 本 · 跳过 3 份 · 失败 0 份")
        XCTAssertTrue(repeated.importedIDs.isEmpty)
        XCTAssertEqual(repeated.skipped.count, 3)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testStopBeforeSecondFileKeepsFirstReportsRemainderAndAllowsRetry() async throws {
        let files = try [sample("保留", pages: 2), sample("稍后", pages: 3), sample("最后", pages: 4)]
        let library = BookLibrary(root: root)
        let task = Task {
            await library.importPDFs(files) { event in
                if event.completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let stopped = await task.value
        XCTAssertEqual(stopped.imported.map(\.fileName), ["保留.pdf"])
        XCTAssertEqual(stopped.unprocessed.map(\.fileName), ["稍后.pdf", "最后.pdf"])
        XCTAssertTrue(stopped.failed.isEmpty)
        XCTAssertTrue(stopped.skipped.isEmpty)
        XCTAssertTrue(stopped.summary.contains("未处理 2 份"))
        let restart = BookLibrary(root: root)
        let after = try await restart.shelf()
        XCTAssertEqual(after.map(\.title), ["保留"])
        XCTAssertEqual(stopped.catalog?.books, after)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).count, 2)
        let retry = await restart.importPDFs(files)
        XCTAssertEqual(retry.summary, "导入 2 本 · 跳过 1 份 · 失败 0 份")
    }

    func testEmptySelectionAndCancellationBeforeStartingWriteNothing() async throws {
        let file = try sample("取消", pages: 4)
        let library = BookLibrary(root: root)
        let empty = await library.importPDFs([])
        XCTAssertTrue(empty.entries.isEmpty)
        XCTAssertNil(empty.catalog)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await library.importPDFs([file])
        }.value
        XCTAssertEqual(cancelled.unprocessed.map(\.fileName), ["取消.pdf"])
        XCTAssertTrue(cancelled.failed.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: root.path))
    }

    func testCancellationDuringIndexWriteReportsOnlyCommittedBooks() async throws {
        let files = try [sample("保留", pages: 3), sample("剩余", pages: 4)]
        let library = BookLibrary(root: root, writeCurrent: { data, file in
            try AtomicFiles.write(data, to: file)
            withUnsafeCurrentTask { $0?.cancel() }
        })
        let report = await Task { await library.importPDFs(files) }.value
        XCTAssertEqual(report.imported.map(\.fileName), ["保留.pdf"])
        XCTAssertEqual(report.unprocessed.map(\.fileName), ["剩余.pdf"])
        let after = try await BookLibrary(root: root).shelf()
        XCTAssertEqual(after.map(\.title), ["保留"])
    }

    func testUnavailableDuplicateNamesRecoveryRouteAndNeverHidesAValidFile() async throws {
        let source = try sample("已有书", pages: 3)
        let library = BookLibrary(root: root)
        let old = try await library.importPDF(from: source)
        try fm.moveItem(at: old.url, to: folder.appending(path: "另存.pdf"))
        let report = await library.importPDFs([source, try sample("新书", pages: 5)])
        let unavailable = try XCTUnwrap(report.skipped.first)
        let detail = report.detail(for: unavailable)
        XCTAssertTrue(detail.contains("已有书"))
        XCTAssertTrue(detail.contains("副本不可用"))
        XCTAssertTrue(detail.contains("「添加 PDF」→「打开一本」"))
        XCTAssertFalse(detail.contains("欢迎页"))
        XCTAssertTrue(detail.contains("打开其他 PDF"))
        XCTAssertEqual(report.imported.map(\.fileName), ["新书.pdf"])
        XCTAssertFalse(fm.fileExists(atPath: old.url.path))
        do {
            _ = try await library.open(id: old.id)
            XCTFail("副本缺失时不能直接从书库打开")
        } catch {
            let message = LibraryError.openingMessage(error)
            XCTAssertTrue(message.contains("「添加 PDF」→「打开一本」"))
            XCTAssertTrue(message.contains("打开其他 PDF"))
        }
        let repaired = try await library.importPDF(from: source)
        XCTAssertEqual(repaired.id, old.id)
        XCTAssertEqual(try Data(contentsOf: old.url), try Data(contentsOf: source))
    }
}
