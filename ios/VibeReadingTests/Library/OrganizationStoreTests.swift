import XCTest
@testable import VibeReading

final class OrganizationStoreTests: LibraryTestCase {
    private func file(_ book: Book) -> URL {
        book.url.deletingLastPathComponent().appending(path: "organization.json")
    }

    private func fixture(_ library: BookLibrary) async throws -> Book {
        let book = try await library.importPDF(from: sample("自制样章", pages: 4))
        var draft = ChapterDraft(book: book)
        try draft.apply(.update(title: "实验", firstPage: 1), at: 0)
        return try await library.saveChapters(draft, for: book)
    }

    private func materials(_ book: Book, chapter: Int = 0) -> ChapterMaterials {
        let value = book.chapters[chapter]
        let source = ChapterOutline.Source(title: value.title, pages: value.pages, startOffset: 0,
                                           endOffset: nil, heading: nil, depth: 0, needsReview: true)
        return ChapterMaterials(bookID: book.id, chapter: value.title, pages: value.pages,
                                chapterVerified: !value.needsReview, sections: [.init(source: source)])
    }

    func testFirstSaveLeavesReaderAndOutputUntouchedEvenAfterSwitchingBooks() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let reader = try writeRecord(for: book, pageIndex: 2)
        let talk = book.url.deletingLastPathComponent().appending(path: "talk.json")
        let draft = Data("讲解草稿与录制位置".utf8)
        try draft.write(to: talk)
        var archive = try await library.organizationArchive(for: book.id)
        XCTAssertTrue(archive.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(book).path))
        let other = try await library.importPDF(from: sample("另一本", pages: 3))
        let before = try Data(contentsOf: marker)
        let local = materials(book)
        XCTAssertNil(archive.begin(local, version: "A", for: book, automatic: true, send: false))
        archive.ignoredInkIDs.insert("本机笔画组")
        try await library.saveOrganization(archive, for: book)
        let loaded = try await library.organizationArchive(for: book.id)
        XCTAssertEqual(loaded.record(for: local.pages)?.latest.materials, local)
        XCTAssertEqual(loaded.ignoredInkIDs, ["本机笔画组"])
        XCTAssertEqual(try Data(contentsOf: recordURL(book)), reader)
        XCTAssertEqual(try Data(contentsOf: talk), draft)
        XCTAssertEqual(try Data(contentsOf: marker), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(other).path))
    }

    func testOldAttemptCannotReplaceEditedVersion() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let local = materials(book)
        var first = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(first.begin(local, version: "A", for: book, automatic: true, send: true))
        try await library.saveOrganization(first, for: book)
        var old = try await library.organizationArchive(for: book.id)
        var expected = try await library.organizationArchive(for: book.id)
        expected.adjust(.init(title: "我的标题", expanded: false), section: local.sections[0], in: local)
        try await library.saveOrganization(expected, for: book)
        XCTAssertTrue(old.finish(task, items: []))
        do {
            try await library.saveOrganization(old, for: book)
            XCTFail("旧请求不能用旧快照覆盖人工修改")
        } catch OrganizationStoreError.outdated { }
        let reloaded = try await library.organizationArchive(for: book.id)
        XCTAssertEqual(reloaded, expected)
        XCTAssertEqual(reloaded.adjustment(for: local.sections[0], in: local)?.title, "我的标题")
    }

    func testRestartAndFailureRememberProcessedVersionsButAllowExplicitRetry() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let local = materials(book)
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(local, version: "A", for: book, automatic: true, send: true))
        XCTAssertNil(archive.begin(local, version: "A", for: book, automatic: true, send: true))
        try await library.saveOrganization(archive, for: book)
        let running = try await library.organizationArchive(for: book.id)
        XCTAssertEqual(running.record(for: local.pages)?.status, .running(task))
        let restarted = BookLibrary(root: root)
        var recovered = try await restarted.organizationArchive(for: book.id)
        XCTAssertEqual(recovered.record(for: local.pages)?.status, .retry)
        XCTAssertFalse(recovered.finish(task, items: []))
        XCTAssertNil(recovered.begin(local, version: "A", for: book, automatic: true, send: true))
        let next = try XCTUnwrap(recovered.begin(local, version: "A", for: book, automatic: false, send: true))
        XCTAssertFalse(recovered.fail(task))
        XCTAssertTrue(recovered.fail(next))
        XCTAssertFalse(recovered.finish(next, items: []))
        XCTAssertEqual(recovered.record(for: local.pages)?.status, .retry)
        XCTAssertNil(recovered.begin(local, version: "A", for: book, automatic: true, send: true))
        XCTAssertNil(recovered.begin(local, version: "B", for: book, automatic: true, send: false))
        try await restarted.saveOrganization(recovered, for: book)
        var again = try await restarted.organizationArchive(for: book.id)
        XCTAssertNil(again.begin(local, version: "B", for: book, automatic: true, send: true), "开权限不补发")
        XCTAssertNil(again.begin(local, version: "A", for: book, automatic: true, send: true))
        XCTAssertEqual(again.records.count, 1)
    }

    func testVersionsKeepLastEnhancedResultDuringRefreshAndRejectStaleTask() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let local = materials(book)
        var archive = try await library.organizationArchive(for: book.id)
        let first = try XCTUnwrap(archive.begin(local, version: "A", for: book, automatic: true, send: true))
        let quote = anchor(book, page: 1)
        let item = OrganizationItem(kind: .supplement, sectionID: local.sections[0].id,
                                    title: "对照组", summary: "温度相同", anchors: [quote])
        XCTAssertTrue(archive.finish(first, items: [item], partial: true))
        let retry = try XCTUnwrap(archive.begin(local, version: "A", for: book, automatic: false, send: true))
        XCTAssertFalse(archive.finish(first, items: []), "同章同版仍要核对请求")
        XCTAssertTrue(archive.fail(retry))
        XCTAssertEqual(archive.record(for: local.pages)?.latest.items, [item])
        let second = try XCTUnwrap(archive.begin(local, version: "B", for: book, automatic: true, send: true))
        XCTAssertTrue(archive.finish(second, items: []))
        try await library.saveOrganization(archive, for: book)
        var loaded = try await library.organizationArchive(for: book.id)
        let record = try XCTUnwrap(loaded.record(for: local.pages))
        XCTAssertEqual(record.latest.version, "B")
        XCTAssertEqual(record.previous?.items.first?.anchors, [quote])
        XCTAssertEqual(record.previous?.partial, true)
        let third = try XCTUnwrap(loaded.begin(local, version: "C", for: book, automatic: false, send: true))
        let fourth = try XCTUnwrap(loaded.begin(local, version: "D", for: book, automatic: false, send: true))
        XCTAssertFalse(loaded.finish(third, items: [item]))
        XCTAssertTrue(loaded.fail(fourth))
        XCTAssertEqual(loaded.record(for: local.pages)?.latest.version, "D")
        XCTAssertEqual(loaded.record(for: local.pages)?.previous?.version, "B")
    }

    private func anchor(_ book: Book, page: Int) -> TextAnchor {
        TextAnchor(page: .init(bookID: book.id, index: page), ranges: [NSRange(location: 0, length: 2)],
                   rects: [CGRect(x: 1, y: 1, width: 2, height: 3)], quote: "实验", needsReview: false)
    }

    func testItemsRequireCurrentSectionCardMessageAndAnchorReferences() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let local = materials(book)
        var section = local.sections[0]
        let card = UUID(), message = UUID()
        section.cards = [.init(id: card, needsReview: false, attachmentIDs: [], messages: [
            .init(id: message, kind: .question, questionID: nil, correctionOf: nil, needsReview: false)
        ])]
        let index = ChapterMaterials(bookID: book.id, chapter: local.chapter, pages: local.pages,
                                     chapterVerified: true, sections: [section])
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(index, version: "A", for: book, automatic: true, send: true))
        let valid = OrganizationItem(kind: .summary, sectionID: section.id, title: "实验",
                                     summary: "一条问题", cardIDs: [card], messageIDs: [message])
        var wrong = valid
        wrong.messageIDs = [UUID()]
        XCTAssertFalse(archive.finish(task, items: [wrong]))
        wrong = valid
        wrong.cardIDs = [UUID()]
        XCTAssertFalse(archive.finish(task, items: [wrong]))
        wrong = valid
        wrong.anchors = [anchor(book, page: 4)]
        XCTAssertFalse(archive.finish(task, items: [wrong]))
        let empty = OrganizationItem(kind: .supplement, sectionID: section.id, title: "猜测", summary: "")
        XCTAssertFalse(archive.finish(task, items: [empty]))
        XCTAssertTrue(archive.finish(task, items: [valid]))
        try await library.saveOrganization(archive, for: book)
        let loaded = try await library.organizationArchive(for: book.id)
        XCTAssertEqual(loaded.record(for: local.pages)?.latest.items, [valid])
    }

    func testOldRangeRemainsReadableAfterSplitButItsReplyCannotReplaceNewBoundaries() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let original = materials(book)
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(original, version: "A", for: book, automatic: true, send: true))
        archive.adjust(.init(title: "原章", expanded: true), section: original.sections[0], in: original)
        try await library.saveOrganization(archive, for: book)
        var late = try await library.organizationArchive(for: book.id)
        var draft = ChapterDraft(book: book)
        try draft.apply(.split(title: "实验", firstPage: 3), at: 0)
        let split = try await library.saveChapters(draft, for: book)
        XCTAssertTrue(late.finish(task, items: []))
        for supplied in [book, split] {
            do {
                try await library.saveOrganization(late, for: supplied)
                XCTFail("即使传入新书也不能更新已拆开的旧章")
            } catch OrganizationStoreError.outdated { }
        }
        var fresh = try await library.organizationArchive(for: book.id)
        for index in 0...1 {
            let section = materials(split, chapter: index)
            XCTAssertNil(fresh.adjustment(for: section.sections[0], in: section))
            XCTAssertNil(fresh.begin(section, version: "B", for: split, automatic: true, send: false))
        }
        try await library.saveOrganization(fresh, for: split)
        var merge = ChapterDraft(book: split)
        try merge.apply(.mergeNext, at: 0)
        let merged = try await library.saveChapters(merge, for: split)
        var restored = try await library.organizationArchive(for: book.id)
        XCTAssertEqual(restored.record(for: 0..<4)?.latest.materials, original)
        XCTAssertEqual(restored.adjustment(for: original.sections[0], in: original)?.title, "原章")
        XCTAssertNil(restored.begin(original, version: "C", for: merged, automatic: true, send: false))
        try await library.saveOrganization(restored, for: merged)
        XCTAssertEqual(restored.record(for: 0..<2)?.latest.materials.chapter, "实验")
        XCTAssertEqual(restored.record(for: 2..<4)?.latest.materials.chapter, "实验")
    }

    func testReliableHeadingCarriesEditsAcrossRangesButUncertainSectionDoesNot() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        var archive = try await library.organizationArchive(for: book.id)
        func sample(_ pages: Range<Int>, uncertain: Bool) -> ChapterMaterials {
            let source = ChapterOutline.Source(title: "实验", pages: 1..<pages.upperBound, startOffset: 0, endOffset: nil,
                                               heading: anchor(book, page: 1), depth: 1, needsReview: uncertain)
            return ChapterMaterials(bookID: book.id, chapter: "实验", pages: pages, chapterVerified: true,
                                    sections: [.init(source: source)])
        }
        let old = sample(0..<4, uncertain: false)
        let reliable = sample(0..<2, uncertain: false)
        let uncertain = sample(0..<2, uncertain: true)
        archive.adjust(.init(title: "变量", expanded: false), section: old.sections[0], in: old)
        XCTAssertEqual(archive.adjustment(for: reliable.sections[0], in: reliable)?.expanded, false)
        XCTAssertNil(archive.adjustment(for: uncertain.sections[0], in: uncertain))
    }

    func testOutOfSpacePreservesPreviousBytesAndAllowsRetry() async throws {
        let normal = BookLibrary(root: root)
        let book = try await fixture(normal)
        var base = try await normal.organizationArchive(for: book.id)
        XCTAssertNil(base.begin(materials(book), version: "A", for: book, automatic: true, send: false))
        try await normal.saveOrganization(base, for: book)
        let before = try Data(contentsOf: file(book))
        let full = folder.appending(path: "full")
        try Data().write(to: full)
        let library = BookLibrary(root: root, writeOrganization: { bytes, url in
            if FileManager.default.fileExists(atPath: full.path) { throw CocoaError(.fileWriteOutOfSpace) }
            try AtomicFiles.write(bytes, to: url)
        })
        var next = try await library.organizationArchive(for: book.id)
        next.ignoredInkIDs.insert("A")
        do {
            try await library.saveOrganization(next, for: book)
            XCTFail("不能误报保存成功")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        XCTAssertEqual(try Data(contentsOf: file(book)), before)
        try FileManager.default.removeItem(at: full)
        try await library.saveOrganization(next, for: book)
        let disk = try await library.organizationArchive(for: book.id)
        XCTAssertEqual(disk.ignoredInkIDs, ["A"])
    }

    func testDeletedAndReimportedBookRejectsFirstWriteFromOldImport() async throws {
        let library = BookLibrary(root: root)
        let original = try sample("删除重导", pages: 4)
        let book = try await library.importPDF(from: original)
        var old = try await library.organizationArchive(for: book.id)
        old.ignoredInkIDs.insert("旧书")
        let shelf = try await library.shelf()
        _ = try await library.delete(try XCTUnwrap(shelf.first))
        do {
            try await library.saveOrganization(old, for: book)
            XCTFail("已经删书，旧任务不可重建目录")
        } catch LibraryError.damaged { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.url.deletingLastPathComponent().path))
        let fresh = try await library.importPDF(from: original)
        do {
            try await library.saveOrganization(old, for: fresh)
            XCTFail("同内容重导仍为新书")
        } catch OrganizationStoreError.outdated { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(book).path))
    }

    func testRejectsArchiveLinksAndReplacedPDFWithoutFollowingOrRewriting() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let archive = try await library.organizationArchive(for: book.id)
        let other = try sample("不同内容", pages: 2)
        let before = try Data(contentsOf: other)
        try FileManager.default.createSymbolicLink(at: file(book), withDestinationURL: other)
        do {
            _ = try await library.organizationArchive(for: book.id)
            XCTFail("禁止读取链接目标")
        } catch LibraryError.damaged { }
        do {
            try await library.saveOrganization(archive, for: book)
            XCTFail("禁止覆盖链接")
        } catch LibraryError.damaged { }
        XCTAssertEqual(try Data(contentsOf: other), before)
        try FileManager.default.removeItem(at: file(book))
        try before.write(to: book.url, options: .atomic)
        do {
            _ = try await library.organizationArchive(for: book.id)
            XCTFail("不能用另一份副本读取本书整理")
        } catch LibraryEditError.mismatchedSource { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(book).path))
    }

    func testCannotOverwriteDamagedRecordEvenIfOuterBookAndFileRevisionMatch() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(materials(book), version: "A", for: book, automatic: true, send: true))
        try await library.saveOrganization(archive, for: book)
        var pending = try await library.organizationArchive(for: book.id)
        XCTAssertTrue(pending.fail(task))
        let url = file(book)
        let original = try String(contentsOf: url, encoding: .utf8)
        let corrupt = Data(original.replacingOccurrences(of: #""version":"A""#, with: #""version":"""#).utf8)
        try corrupt.write(to: url, options: .atomic)
        do {
            try await library.saveOrganization(pending, for: book)
            XCTFail("无法核实的任务版本应保留供恢复")
        } catch LibraryError.damaged { }
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testRevisionChangeInvalidatesRunningRequestEvenWhenPageRangeAndTitleReturn() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let local = materials(book)
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(local, version: "A", for: book, automatic: true, send: true))
        try await library.saveOrganization(archive, for: book)
        var draft = ChapterDraft(book: book)
        try draft.apply(.update(title: "改名", firstPage: 1), at: 0)
        let changed = try await library.saveChapters(draft, for: book)
        var restore = ChapterDraft(book: changed)
        try restore.apply(.update(title: local.chapter, firstPage: 1), at: 0)
        let restored = try await library.saveChapters(restore, for: changed)
        var recovered = try await library.organizationArchive(for: restored.id)
        XCTAssertEqual(recovered.record(for: local.pages)?.status, .retry)
        XCTAssertFalse(recovered.finish(task, items: []))
        XCTAssertNil(recovered.begin(local, version: "A", for: restored, automatic: true, send: true))
    }

    func testFailedRefreshesKeepLastAIAndReturningToItsVersionUsesItWithoutSending() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let local = materials(book)
        var archive = try await library.organizationArchive(for: book.id)
        let task = try XCTUnwrap(archive.begin(local, version: "A", for: book, automatic: true, send: true))
        let item = OrganizationItem(kind: .supplement, sectionID: local.sections[0].id, title: "对照组",
                                    summary: "等量", anchors: [anchor(book, page: 1)])
        XCTAssertTrue(archive.finish(task, items: [item]))
        for version in ["B", "C"] {
            let refresh = try XCTUnwrap(archive.begin(local, version: version, for: book, automatic: true, send: true))
            XCTAssertTrue(archive.fail(refresh))
            try await library.saveOrganization(archive, for: book)
            archive = try await library.organizationArchive(for: book.id)
            XCTAssertEqual(archive.record(for: local.pages)?.latest.version, version)
            XCTAssertEqual(archive.record(for: local.pages)?.previous?.items, [item])
        }
        XCTAssertNil(archive.begin(local, version: "A", for: book, automatic: true, send: true))
        XCTAssertEqual(archive.record(for: local.pages)?.latest.items, [item])
        XCTAssertEqual(archive.record(for: local.pages)?.status, .ready)
        XCTAssertEqual(archive.record(for: local.pages)?.previous?.version, "C")
    }

    func testLocalOnlyVersionsKeepPreviousLocalAndUnverifiedChapterNeverStartsRequest() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("无可靠分章", pages: 3))
        let local = materials(book)
        var archive = try await library.organizationArchive(for: book.id)
        for version in ["A", "B", "C"] {
            XCTAssertNil(archive.begin(local, version: version, for: book, automatic: true, send: true))
        }
        XCTAssertEqual(archive.record(for: local.pages)?.latest.version, "C")
        XCTAssertEqual(archive.record(for: local.pages)?.previous?.version, "B")
        XCTAssertEqual(archive.record(for: local.pages)?.status, .local)
    }

    func testBrokenChaptersKeepReadOnlyHistoryAndInvalidateRepliesEvenWithSameRevision() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let chapterURL = book.url.deletingLastPathComponent().appending(path: "chapters.json")
        let valid = try Data(contentsOf: chapterURL)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        let missingFields = try JSONSerialization.data(withJSONObject: ["revision": try XCTUnwrap(fields["revision"])])
        let invalidEntries = try JSONSerialization.data(withJSONObject: fields.merging([
            "entries": [["start": 1, "title": "缺少首页"]]
        ]) { _, new in new })
        let local = materials(book)
        var initial = try await library.organizationArchive(for: book.id)
        let first = try XCTUnwrap(initial.begin(local, version: "A", for: book, automatic: true, send: true))
        let item = OrganizationItem(kind: .supplement, sectionID: local.sections[0].id,
                                    title: "对照", summary: "等量", anchors: [anchor(book, page: 1)])
        XCTAssertTrue(initial.finish(first, items: [item]))
        initial.adjust(.init(title: "对照说明", expanded: false), section: local.sections[0], in: local)
        try await library.saveOrganization(initial, for: book)

        for damaged in [missingFields, invalidEntries, Data("{".utf8)] {
            var active = try await library.organizationArchive(for: book.id)
            let task = try XCTUnwrap(active.begin(local, version: "B", for: book, automatic: false, send: true))
            try await library.saveOrganization(active, for: book)
            let before = try Data(contentsOf: file(book))
            var stale = try await library.organizationArchive(for: book.id)
            XCTAssertTrue(stale.finish(task, items: []))
            try damaged.write(to: chapterURL, options: .atomic)
            var history = try await library.organizationArchive(for: book.id)
            XCTAssertTrue(history.isReadOnly)
            XCTAssertEqual(history.record(for: local.pages)?.previous?.items, [item])
            XCTAssertEqual(history.adjustment(for: local.sections[0], in: local)?.title, "对照说明")
            XCTAssertEqual(history.record(for: local.pages)?.status, .retry)
            XCTAssertFalse(history.finish(task, items: []))
            XCTAssertNil(history.begin(local, version: "C", for: book, automatic: false, send: true))
            for blocked in [history, stale] {
                do {
                    try await library.saveOrganization(blocked, for: book)
                    XCTFail("分章损坏不能写入")
                } catch OrganizationStoreError.outdated { }
            }
            XCTAssertEqual(try Data(contentsOf: file(book)), before)
            XCTAssertEqual(try Data(contentsOf: chapterURL), damaged)
            try valid.write(to: chapterURL, options: .atomic)
            var repaired = try await library.organizationArchive(for: book.id)
            XCTAssertFalse(repaired.finish(task, items: []), "修复同一目录后旧回包也不能复活")
            do {
                try await library.saveOrganization(stale, for: book)
                XCTFail("修复同一目录后旧快照也应失效")
            } catch OrganizationStoreError.outdated { }
        }
    }

    func testMissingChapterFileAllowsLocalSaveButDamagedAutomaticIndexIsReadOnly() async throws {
        let library = BookLibrary(root: root)
        let book = try await library.importPDF(from: sample("未手工调整目录", pages: 3))
        let chapterURL = book.url.deletingLastPathComponent().appending(path: "chapters.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: chapterURL.path))
        var automatic = try await library.organizationArchive(for: book.id)
        XCTAssertFalse(automatic.isReadOnly)
        automatic.ignoredInkIDs.insert("A")
        try await library.saveOrganization(automatic, for: book)
        let before = try Data(contentsOf: file(book))
        try Data("{".utf8).write(to: chapterURL)
        var history = try await library.organizationArchive(for: book.id)
        XCTAssertTrue(history.isReadOnly)
        XCTAssertEqual(history.ignoredInkIDs, ["A"])
        history.ignoredInkIDs.insert("B")
        do {
            try await library.saveOrganization(history, for: book)
            XCTFail("损坏的目录不能当作未创建")
        } catch OrganizationStoreError.outdated { }
        XCTAssertEqual(try Data(contentsOf: file(book)), before)
    }

}

extension OrganizationStoreTests {
    func testRejectsForeignOrOutOfSectionHeadingAndDuplicateSectionWithoutReplacingArchive() async throws {
        let library = BookLibrary(root: root)
        let book = try await fixture(library)
        let local = materials(book)
        let empty = try await library.organizationArchive(for: book.id)
        var archive = empty
        _ = archive.begin(local, version: "a", for: book, automatic: true, send: false)
        try await library.saveOrganization(archive, for: book)
        let original = try Data(contentsOf: file(book))
        typealias Object = [String: Any]
        for damage in ["foreign", "wrongSection", "offset", "duplicate"] {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? Object)
            var contents = try XCTUnwrap(json["contents"] as? Object)
            var records = try XCTUnwrap(contents["records"] as? [Object])
            var latest = try XCTUnwrap(records[0]["latest"] as? Object)
            var index = try XCTUnwrap(latest["materials"] as? Object)
            var heading = anchor(book, page: damage == "wrongSection" ? 1 : 0)
            if damage == "foreign" { heading.page = .init(bookID: "other", index: 0) }
            if damage == "offset" { heading.ranges[0].location = 2 }
            let source = ChapterOutline.Source(title: heading.quote, pages: 0..<1, startOffset: 0,
                                               endOffset: nil, heading: heading, depth: 1, needsReview: false)
            let section = ChapterMaterials.Section(source: source)
            let data = try JSONEncoder().encode(damage == "duplicate" ? [section, section] : [section])
            index["sections"] = try JSONSerialization.jsonObject(with: data)
            latest["materials"] = index
            records[0]["latest"] = latest
            contents["records"] = records
            json["contents"] = contents
            let corrupted = try JSONSerialization.data(withJSONObject: json)
            try corrupted.write(to: file(book), options: .atomic)
            do {
                _ = try await library.organizationArchive(for: book.id)
                XCTFail("应拒绝损坏的来源 \(damage)")
            } catch LibraryError.damaged {}
            XCTAssertEqual(try Data(contentsOf: file(book)), corrupted)
            let current = try await library.current()
            XCTAssertEqual(current?.id, book.id)
        }
    }
}
