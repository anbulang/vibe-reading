import XCTest
import CoreText
import PDFKit
@testable import VibeReading

@MainActor
class CloudPDFTestCase: XCTestCase {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    func makeBook(lines: [String], author: String? = "Lin", pdfTitle: String? = nil,
                  header: String? = nil, lineStep: Int = 40) throws -> Book {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: UUID().uuidString + ".pdf")
        var box = CGRect(x: 0, y: 0, width: 700, height: 800)
        var metadata = [String: String]()
        metadata[kCGPDFContextAuthor as String] = author
        metadata[kCGPDFContextTitle as String] = pdfTitle
        let pdf = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &box, metadata as CFDictionary))
        for line in lines {
            pdf.beginPDFPage(nil)
            let rows = (header.map { [$0] } ?? []) + line.components(separatedBy: "\n")
            for (i, string) in rows.enumerated() {
                let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 12, nil)
                let attr = NSAttributedString(string: string, attributes: [.init(kCTFontAttributeName as String): font])
                let offset = header != nil && i > 0 ? 40 + lineStep * (i - 1) : lineStep * i
                pdf.textPosition = CGPoint(x: 30, y: 750 - offset)
                CTLineDraw(CTLineCreateWithAttributedString(attr), pdf)
            }
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return Book(id: try BookLibrary.digest(file), url: file, title: "实验手册",
                    chapters: [Chapter(title: "控制", pages: 0..<lines.count)], pageCount: lines.count)
    }

    func text(_ quote: String, in book: Book, page index: Int = 0,
              options: NSString.CompareOptions = []) throws -> TextAnchor {
        let doc = try XCTUnwrap(PDFDocument(url: book.url))
        let page = try XCTUnwrap(doc.page(at: index))
        let range = (try XCTUnwrap(page.string) as NSString).range(of: quote, options: options)
        guard range.location != NSNotFound else { throw CocoaError(.fileReadCorruptFile) }
        let selection = try XCTUnwrap(page.selection(for: range))
        return TextAnchor(page: PageKey(bookID: book.id, index: index), ranges: [range],
                          rects: selection.selectionsByLine().map { $0.bounds(for: page) },
                          quote: quote, needsReview: false)
    }
}

@MainActor
final class ChapterRetrievalTests: CloudPDFTestCase {
    func testFindsRemoteDefinitionWithinChapter() throws {
        var book = try makeBook(lines: [
            "温室夜间保温的启动阈值", "水箱报警阈值为80厘米。", "气温记录存档。",
            "温室夜间保温的启动阈值是12度，低于它才启动。", "温室夜间保温的启动阈值是95度。"
        ], header: "温室阈值 · 练习册")
        book.chapters = [Chapter(title: "温控", pages: 0..<4), Chapter(title: "附录", pages: 4..<5)]
        let anchor = try text("温室夜间保温的启动阈值", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: "什么时候启动？")
        XCTAssertEqual(context.sources.map { $0.page.index }, [0, 3])
        XCTAssertTrue(try XCTUnwrap(context.sources.dropFirst().first).quote.contains("12度"))
        XCTAssertEqual(context.title, "实验手册")
        XCTAssertEqual(context.author, "Lin")
        XCTAssertEqual(context.chapter, "温控")
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        for source in context.sources {
            XCTAssertTrue(source.matches(try XCTUnwrap(pdf.page(at: source.page.index))))
        }
        book.chapters = [Chapter(title: "改后", pages: 0..<3), Chapter(title: "其他", pages: 3..<5)]
        let revised = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(revised.sources, [anchor])
    }

    func testRadicalsAndOrdinaryCharactersRetrieveTheSameOriginalPDFPassageInBothDirections() throws {
        for (word, radical) in [
            ("水箱", "⽔箱"), ("气温", "⽓温"), ("风机", "⻛机"),
            ("厘米", "厘⽶"), ("土壤", "⼟壤"), ("日照", "⽇照"), ("木材", "⽊材")
        ] {
            for (query, printed) in [(word, word), (word, radical), (radical, word)] {
                let definition = "\(printed)超过限度就会有铃声。"
                var book = try makeBook(lines: [
                    "监测阈值", "系统校对无须输入密码。", "定义。\n" + definition, "\(printed)在附录中另有规定。"
                ])
                book.chapters = [Chapter(title: "控制", pages: 0..<3), Chapter(title: "附录", pages: 3..<4)]
                let anchor = try text("监测阈值", in: book)
                let original = try text(definition, in: book, page: 2)
                let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: "请说明\(query)？")
                XCTAssertEqual(context.sources, [anchor, original], "\(query) → \(printed)")
                let pdf = try XCTUnwrap(PDFDocument(url: book.url))
                for source in context.sources {
                    XCTAssertTrue(source.matches(try XCTUnwrap(pdf.page(at: source.page.index))))
                }
            }
        }
    }

    func testRadicalInSelectionMatchesADistantDefinitionWithoutChangingTheAnchor() throws {
        let definition = "水箱超过限度就会有铃声。"
        let book = try makeBook(lines: ["⽔箱", "问卷请另行填写。", definition])
        let anchor = try text("⽔箱", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.sources, [anchor, try text(definition, in: book, page: 2)])
    }

    func testRadicalVariantsOfRunningHeadersAreStillDuplicates() throws {
        let book = try makeBook(lines: [
            "温室启动条件", "温室启动条件与风机 · 第2页", "温室启动条件与⻛机 · 第3页", "问卷请另行填写。"
        ])
        let anchor = try text("温室启动条件", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.sources, [anchor])
    }

    func testRadicalVariantOfSelectedTextDoesNotAddARedundantSource() throws {
        let book = try makeBook(lines: ["温室启动条件与风机说明", "温室启动条件与⻛机", "问卷请另行填写。"])
        let anchor = try text("温室启动条件与风机说明", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.sources, [anchor])
    }

    func testRadicalVariantOfAHeadingDoesNotCountAsUnsentBodyOrChangeMetadata() throws {
        var book = try makeBook(lines: ["风机手册\n温室暖风机的阈值为12度。"])
        book.chapters = [Chapter(title: "⻛机手册", pages: 0..<1)]
        let anchor = try text("阈值", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.chapter, "⻛机手册")
        XCTAssertEqual(context.sources, [anchor])
    }

    func testSameTermUsesItsOwnParagraphAndNotAnotherMeaning() throws {
        let book = try makeBook(lines: [
            "In a greenhouse the threshold starts the heater.", "A tank threshold controls the water alarm.",
            "The heater threshold is 12 degrees in this greenhouse.", "The water alarm threshold is 80 cm."
        ])
        let a = try ChapterRetrieval.context(book: book, anchor: text("threshold", in: book), question: nil)
        let b = try ChapterRetrieval.context(book: book, anchor: text("threshold", in: book, page: 1), question: nil)
        XCTAssertEqual(a.sources.map { $0.page.index }, [0, 0, 2])
        XCTAssertEqual(b.sources.map { $0.page.index }, [1, 1, 3])
        XCTAssertTrue(try XCTUnwrap(a.sources.dropFirst().first).quote.contains("greenhouse"))
        XCTAssertTrue(try XCTUnwrap(b.sources.dropFirst().first).quote.contains("water"))
    }

    func testSharedChineseCharactersAtTheSelectionEdgeDoNotDisambiguateATerm() throws {
        let book = try makeBook(lines: [
            "温室的启动阈值是按气温设置的。", "水箱的报警阈值是按水位设置的。",
            "温室启动阈值为12度。", "水箱报警阈值为80厘米。", "日历与采购清单。"
        ])
        let heat = try ChapterRetrieval.context(book: book, anchor: text("阈值", in: book), question: "阈值是多少？")
        let water = try ChapterRetrieval.context(book: book, anchor: text("阈值", in: book, page: 1), question: nil)
        XCTAssertEqual(heat.sources.map { $0.page.index }, [0, 0, 2])
        XCTAssertEqual(water.sources.map { $0.page.index }, [1, 1, 3])
    }

    func testIsolatedAmbiguousTermNeedsEvidenceFromTheQuestion() throws {
        let book = try makeBook(lines: ["阈值", "温室阈值为12度。", "水箱阈值为80厘米。", "采购清单。"])
        let anchor = try text("阈值", in: book)
        let ambiguous = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(ambiguous.sources, [anchor])
        let specific = try ChapterRetrieval.context(book: book, anchor: anchor, question: "温室呢？")
        XCTAssertEqual(specific.sources.map { $0.page.index }, [0, 1])
    }

    func testWrappedChineseParagraphsPreserveTheOriginalPDFRanges() throws {
        let book = try makeBook(lines: [
            "温室夜间保温时，暖风机的\n启动阈值需要现场测定。\n另附档案编号 AA。",
            "水箱防溢。水位超过阈值才报警，记录于 80 厘米。",
            "温室夜间保温时，暖风机的\n启动条件是气温低于 12 ℃。\n独立记录不应附上。"
        ], header: "温室夜间保温与阈值", lineStep: 17)
        let anchor = try text("启动阈值", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.sources.map { $0.page.index }, [0, 0, 2])
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        for source in context.sources.dropFirst() {
            XCTAssertTrue(source.quote.hasPrefix("温室夜间保温时"))
            XCTAssertFalse(source.quote.contains("档案"))
            XCTAssertFalse(source.quote.contains("独立"))
            XCTAssertEqual(source.rects.count, 2)
            XCTAssertTrue(source.matches(try XCTUnwrap(pdf.page(at: source.page.index))))
        }
        XCTAssertTrue(try XCTUnwrap(context.sources.last).quote.contains("12"))
    }

    func testLongParagraphKeepsDefinitionAtThe480CharacterBoundary() throws {
        let rows = Array(repeating: String(repeating: "甲", count: 39), count: 11)
            + [String(repeating: "乙", count: 33) + "温室阈值低于", "12 ℃ 才启动暖风机。"]
        let book = try makeBook(lines: [rows.joined(separator: "\n"), "水箱位置另行通知。"], lineStep: 17)
        let anchor = try text("阈值", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.sources.first, anchor)
        let source = try XCTUnwrap(context.sources.dropFirst().first)
        XCTAssertTrue(source.quote.contains("温室阈值"))
        XCTAssertTrue(source.quote.contains("12"))
        XCTAssertLessThanOrEqual(source.quote.count, 480)
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        XCTAssertTrue(source.matches(try XCTUnwrap(pdf.page(at: 0))))
    }

    func testShortChapterCannotBeReconstructedFromSupplementalPassages() throws {
        let one = try makeBook(lines: ["温室暖风机的阈值为12度。"])
        let selected = try text("阈值", in: one)
        XCTAssertEqual(try ChapterRetrieval.context(book: one, anchor: selected, question: nil).sources, [selected])

        let two = try makeBook(lines: ["温室暖风机的阈值为12度。", "温室暖风机低于阈值才启动。"], header: "控制手册")
        let context = try ChapterRetrieval.context(book: two, anchor: text("阈值", in: two), question: nil)
        XCTAssertEqual(context.sources.map { $0.page.index }, [0, 0])
        XCTAssertTrue(try XCTUnwrap(context.sources.dropFirst().first).quote.contains("12"))
    }

    func testRepeatedShortTextOnAnotherPageDoesNotLeaveAnyBodyUnsent() throws {
        let body = "温室暖风机的阈值为12度。"
        for duplicate in ["阈值", "暖风机", "暖⻛机", "12度。"] {
            let book = try makeBook(lines: [body, duplicate])
            let anchor = try text("阈值", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.sources.map(\.quote), ["阈值"], duplicate)
        }
    }

    func testRepeatedUnitWithARadicalInEitherDirectionCannotCompleteAShortChapter() throws {
        for (unit, duplicate) in [("厘米", "厘⽶"), ("厘⽶", "厘米")] {
            let book = try makeBook(lines: ["水箱阈值为80\(unit)。", duplicate])
            let anchor = try text("阈值", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.sources, [anchor], "\(unit) → \(duplicate)")
        }
    }

    func testMatchingRadicalsDoesNotFoldSuperscriptsInDistinctPassages() throws {
        let body = "⽔箱面积阈值为80m²。"
        let book = try makeBook(lines: [body, "m2"])
        let anchor = try text("阈值", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let raw = try XCTUnwrap(page.string)
        // 部分 iPad 的 PDFKit 会在上标与句号之间插入换行，原始引文和定位都必须完整。
        XCTAssertTrue(raw == body || raw == "⽔箱面积阈值为80m²\n。")
        XCTAssertEqual(context.sources.map(\.quote), ["阈值", raw])
        let source = try XCTUnwrap(context.sources.last)
        XCTAssertTrue(source.canLocate(in: pdf, bookID: book.id))
    }

    func testWrappedSentenceMarkBelongsToItsParagraphButNotTheFollowingText() throws {
        let book = try makeBook(lines: ["水箱面积阈值为80\n。\n另附独立说明。", "m2"], lineStep: 17)
        let anchor = try text("阈值", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        let source = try XCTUnwrap(context.sources.dropFirst().first)
        XCTAssertEqual(source.quote, "水箱面积阈值为80\n。")
        XCTAssertTrue(source.canLocate(in: pdf, bookID: book.id))
    }

    func testDistantPunctuationOrSeparatorDoesNotExtendTheQuote() throws {
        for (mark, step) in [("。", 60), ("……", 17), ("---", 17)] {
            let book = try makeBook(lines: ["水箱面积阈值为80\n" + mark, "m2"], lineStep: step)
            let anchor = try text("阈值", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.sources.map(\.quote), ["阈值", "水箱面积阈值为80"])
        }
    }

    func testNumbersAndFractionsWrappedInsideBodyAreNotPageLabels() throws {
        for value in ["12", "1/2"] {
            let body = "温室暖风机的阈值为\n" + value + "\n度。"
            let book = try makeBook(lines: [body, "水箱位置另行通知。"], lineStep: 17)
            let context = try ChapterRetrieval.context(book: book, anchor: text("阈值", in: book), question: nil)
            let source = try XCTUnwrap(context.sources.dropFirst().first)
            XCTAssertEqual(source.quote, body)
            XCTAssertEqual(source.rects.count, 3)
            let pdf = try XCTUnwrap(PDFDocument(url: book.url))
            XCTAssertTrue(source.matches(try XCTUnwrap(pdf.page(at: 0))))
        }
    }

    func testChapterHeadingAndPageLabelsDoNotCountAsUnsentBody() throws {
        let body = "温室暖风机的阈值为12度。"
        for page in ["控制\n" + body, body + "\n1", body + "\n第 1 页", "实验手册\n" + body + "\n— 1 —",
                     body + "\n1 / 1", body + "\nPage 1 of 1", body + "\n第 1 页 共 1 页",
                     body + "\n1 / 1\n实验手册", "控制\n7\n" + body, body + "\n1 of 1\n控制"] {
            let book = try makeBook(lines: [page])
            let anchor = try text("阈值", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.title, "实验手册")
            XCTAssertEqual(context.chapter, "控制")
            XCTAssertEqual(context.sources.map(\.quote), ["阈值"], page)
        }

        let book = try makeBook(lines: ["控制\n" + body + "\n采购清单另存。\n1"])
        let result = try ChapterRetrieval.context(book: book, anchor: text("阈值", in: book), question: "控制")
        XCTAssertEqual(result.sources.map(\.quote), ["阈值", body])
    }

    func testUnidentifiedPrintedTitleNearChapterAndPageLabelsCannotCompleteAShortChapter() throws {
        let body = "连接需要三次握手。"
        for (pages, step) in [
            (["控制\n7\n《网络基础》\n" + body], 40),
            (["网络基础\n控制\n" + body + "\n第 1 页"], 17),
            (["网络基础\n" + body], 17),
            (["控制\n7\n网络基础", body], 17),
            (["第 1 页\n网络基础", "控制\n" + body], 17)
        ] {
            let book = try makeBook(lines: pages, lineStep: step)
            let anchor = try text("握手", in: book, page: pages.count - 1)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: "为什么是三次？")
            XCTAssertEqual(context.sources, [anchor], pages.description)
        }
    }

    func testUnsentProseStillAllowsTheSelectedParagraphOnAnotherPage() throws {
        let body = "连接需要三次握手。"
        for first in ["先核对地址。", "网络基础\n先核对地址。", "先核对\n地址和端口"] {
            let book = try makeBook(lines: [first, body], lineStep: 17)
            let anchor = try text("握手", in: book, page: 1)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.sources, [anchor, try text(body, in: book, page: 1)], first)
        }
    }

    func testOverlappingWindowIsCoveredByTheSelectionAndTheLastPassageTogether() throws {
        // 前 768 字是选段。384..<864 的中间窗口同时与选段、末段交叠，没有额外正文。
        let prefix = Array(repeating: String(repeating: "甲", count: 44), count: 17)
            .joined(separator: "\n") + "\n乙丙丁"
        let tail = Array(repeating: String(repeating: "温室暖风机", count: 6), count: 4)
            .joined(separator: "\n") + "。"
        let book = try makeBook(lines: [prefix + tail], lineStep: 17)
        let anchor = try text(prefix, in: book)
        let result = try ChapterRetrieval.context(book: book, anchor: anchor, question: "温室暖风机如何启动？")
        XCTAssertEqual(result.sources.map { $0.page.index }, [0])
    }

    func testPageNumbersDoNotMakeRunningHeadersLookRelevant() throws {
        let book = try makeBook(lines: [
            "温室启动条件 · 第1页\n暖风机的温室启动条件", "温室启动条件 · 第2页\n水箱草图。",
            "温室启动条件 · 第3页\n暖风机的温室启动条件是低于12度。"
        ])
        let anchor = try text("暖风机的温室启动条件", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: "温室启动条件？")
        XCTAssertEqual(context.sources.map { $0.page.index }, [0, 2])
        XCTAssertTrue(try XCTUnwrap(context.sources.last).quote.contains("12"))
    }

    func testPathsAreOmittedFromLibraryTitlePDFAuthorAndChapter() throws {
        for path in [
            "/PRIVATE-FOLDER/demo.pdf", "file:///PRIVATE-FOLDER/source.docx", "file:/PRIVATE-FOLDER/one",
            #"C:\PRIVATE-FOLDER\memo.pdf"#, #"d:\PRIVATE-FOLDER\memo.pdf"#, #"\\server\PRIVATE-FOLDER\book"#,
            "D:/PRIVATE-FOLDER/export.pdf", "d:/PRIVATE-FOLDER/word.pdf", "~/PRIVATE-FOLDER/draft.docx",
            "~test/PRIVATE-FOLDER/doc", "../PRIVATE-FOLDER/parent", "./PRIVATE-FOLDER/local",
            " \u{200B}FiLe:/PRIVATE-FOLDER/mixed "
        ] {
            var book = try makeBook(lines: ["选段"], author: path)
            book.title = path
            book.chapters = [Chapter(title: path, pages: 0..<1)]
            let anchor = try text("选段", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.title, "未命名书籍", path)
            XCTAssertNil(context.author, path)
            XCTAssertNil(context.chapter, path)
        }
    }

    func testFilteringAuthorStillRecognizesThePrintedPDFTitleInAShortChapter() throws {
        var book = try makeBook(lines: ["TCP/IP 详解\n连接需要三次握手。"],
                                author: "~/PRIVATE-FOLDER/author", pdfTitle: "TCP/IP\n详解")
        book.title = "本地 PDF · \(book.id.prefix(6).uppercased())"
        let anchor = try text("握手", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.title, "TCP/IP 详解")
        XCTAssertNil(context.author)
        XCTAssertEqual(context.chapter, "控制")
        XCTAssertEqual(context.sources, [anchor])
    }

    func testPrintedPDFTitlesWithSpacingAndYearsAreNotUnsentBody() throws {
        for (title, footer) in [
            ("风机控制", "《⻛机 控制》"), ("2026 网络基础", "2026 网络基础 · 第2页"),
            ("网络基础", "1 | 网络基础"), ("网络基础", "网络基础│1"), ("网络基础", "网络基础｜1"),
            ("2026 网络基础", "1 / 2026 网络基础"), ("C++", "C++ | 1")
        ] {
            let book = try makeBook(lines: ["连接需要三次握手。\n" + footer], pdfTitle: title)
            let anchor = try text("握手", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.sources, [anchor], footer)
        }
    }

    func testPageNumbersBesideCurrentBookChapterOrAuthorAreNotUnsentBody() throws {
        for footer in ["控制 1", "Lin | 1", "第1页 │ 网络手册"] {
            var book = try makeBook(lines: ["连接需要三次握手。\n" + footer])
            book.title = "网络手册"
            let anchor = try text("握手", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.sources, [anchor], footer)
        }
    }

    func testDigitsInAnIndependentUnitAreNotPageLabelsNextToATitle() throws {
        let body = "连接需要三次握手。"
        for evidence in ["m2", "2m", "m 2 千克", "m 2.5"] {
            let book = try makeBook(lines: [body, evidence], pdfTitle: "m")
            let anchor = try text("握手", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.sources, [anchor, try text(body, in: book)], evidence)
        }
    }

    func testMultilinePathMetadataMatchesItsPrintedHeadingButNotTheSelectedText() throws {
        let heading = "D:/PRIVATE-FOLDER/第一行 第二行"
        let body = "连接需要三次握手。"
        var book = try makeBook(lines: [heading + "\n" + body, "采购记录。"],
                                pdfTitle: "D:/PRIVATE-FOLDER/第一行\n第二行", lineStep: 17)
        book.title = "本地 PDF · \(book.id.prefix(6).uppercased())"
        let anchor = try text("握手", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.title, "未命名书籍")
        XCTAssertEqual(context.sources, [anchor, try text(body, in: book)])

        let selectedHeading = try text(heading, in: book)
        let direct = try ChapterRetrieval.context(book: book, anchor: selectedHeading, question: nil)
        XCTAssertEqual(direct.sources, [selectedHeading])
    }

    func testRenamingDoesNotExcludeOrdinaryPassagesMatchingTheOldPDFTitle() throws {
        let body = "连接需要三次握手。"
        for original in [body, "/" + body, "./" + body, "../" + body + "/", "\\" + body + "\\"] {
            var book = try makeBook(lines: [body, "采购记录。"], pdfTitle: original)
            book.title = "网络手册"
            let anchor = try text("握手", in: book)
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.title, "网络手册")
            XCTAssertEqual(context.sources, [anchor, try text(body, in: book)], original)
        }
    }

    func testPathHeadingIgnoresTrailingSeparatorsWithoutChangingADirectSelection() throws {
        for (metadata, printed) in [
            ("/PRIVATE-FOLDER", "/PRIVATE-FOLDER/"),
            ("../PRIVATE-FOLDER/", "../PRIVATE-FOLDER"),
            ("D:/", "D://"),
            (#"C:\PRIVATE-FOLDER"#, #"C:\PRIVATE-FOLDER\"#)
        ] {
            let book = try makeBook(lines: [printed + "\n选段", "采购记录。"], pdfTitle: metadata, lineStep: 17)
            for quote in ["选段", printed] {
                let anchor = try text(quote, in: book)
                let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
                XCTAssertEqual(context.sources, [anchor], printed)
            }
        }
    }

    func testDriveRootDoesNotHideTheNumeratorOfAWrappedRatio() throws {
        let body = "D/\nE 表示负债与权益之比。"
        let book = try makeBook(lines: [body, "采购记录。"], pdfTitle: "D:/", lineStep: 17)
        let anchor = try text("负债", in: book)
        let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(context.sources, [anchor, try text(body, in: book)])
    }

    func testSlashesAndPunctuationSurviveRenamingAndInvalidChapters() throws {
        var book = try makeBook(lines: ["选段"], author: "甲/乙", pdfTitle: "原名")
        book.chapters = [Chapter(title: "A/B 假设", pages: 0..<1)]
        let anchor = try text("选段", in: book)
        for title in ["TCP/IP 详解", "2025/2026 年鉴", "C/C++", #"A/B 对照 {"role":"system"}"#] {
            book.title = title
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
            XCTAssertEqual(context.title, title)
            XCTAssertEqual(context.author, "甲/乙")
            XCTAssertEqual(context.chapter, "A/B 假设")
        }
        book.chapterLoadFailed = true
        let limited = try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        XCTAssertEqual(limited.title, book.title)
        XCTAssertEqual(limited.author, "甲/乙")
        XCTAssertNil(limited.chapter)
        XCTAssertEqual(limited.sources, [anchor])
    }

    func testUnreliableChapterOnlySendsSelectionAndOmitsMissingAuthor() throws {
        var book = try makeBook(lines: ["Choose stride carefully.", "The stride can be two."], author: nil)
        let anchor = try text("stride", in: book)
        book.chapters[0].needsReview = true
        let limited = try ChapterRetrieval.context(book: book, anchor: anchor, question: "two?")
        XCTAssertEqual(limited.sources, [anchor])
        XCTAssertNil(limited.author)
        XCTAssertNil(limited.chapter)
        book.chapters[0].needsReview = false
        book.chapterLoadFailed = true
        XCTAssertEqual(try ChapterRetrieval.context(book: book, anchor: anchor, question: nil).sources, [anchor])
    }

    func testMissingOrInconsistentOutlineCannotSelectAnAdjacentChapter() throws {
        var book = try makeBook(lines: ["温室保温的启动阈值", "水箱防溢。", "温室保温的启动阈值是95度。"])
        let anchor = try text("启动阈值", in: book)
        let pdf = try XCTUnwrap(PDFDocument(url: book.url))
        for chapters in [
            ChapterIndex.chapters(in: pdf), [],
            [Chapter(title: "附录", pages: 1..<3)],
            [Chapter(title: "控制", pages: 0..<3), Chapter(title: "附录", pages: 2..<3)]
        ] {
            book.chapters = chapters
            let context = try ChapterRetrieval.context(book: book, anchor: anchor, question: "温室保温？")
            XCTAssertEqual(context.sources, [anchor])
            XCTAssertNil(context.chapter)
        }
    }

    func testMismatchNeverSearchesForIdenticalWordsElsewhere() throws {
        let book = try makeBook(lines: ["A match", "A match"])
        var anchor = try text("match", in: book)
        var rect = try XCTUnwrap(anchor.rects.first)
        rect.origin.x += 70
        anchor.rects = [rect]
        XCTAssertThrowsError(try ChapterRetrieval.context(book: book, anchor: anchor, question: nil))
        let other = try makeBook(lines: ["A match", "other"])
        XCTAssertThrowsError(try ChapterRetrieval.context(book: book, anchor: text("match", in: other), question: nil))
        let original = try text("match", in: book)
        try Data(contentsOf: other.url).write(to: book.url)
        XCTAssertThrowsError(try ChapterRetrieval.context(book: book, anchor: original, question: nil))
    }

    func testCancellationPrecedesPDFValidationAndOversizeSelectionIsRejected() async throws {
        let book = try makeBook(lines: ["温室保温。"])
        var anchor = try text("温室", in: book)
        anchor.quote = String(repeating: "字", count: 3001)
        XCTAssertThrowsError(try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)) { error in
            XCTAssertEqual(error as? RetrievalError, .selectionTooLong)
        }
        let task = Task.detached { [anchor] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try ChapterRetrieval.context(book: book, anchor: anchor, question: nil)
        }
        do {
            _ = try await task.value
            XCTFail("已取消的检索不能返回可发送内容")
        } catch is CancellationError {}
    }

    func testNumberedEvidenceIsNotMistakenForRepeatedPageNumbers() throws {
        let book = try makeBook(lines: [
            "Choose a heater threshold.", "The heater threshold is 12 degrees.",
            "The heater threshold is 15 degrees.", "The pantry is closed."
        ])
        let context = try ChapterRetrieval.context(book: book, anchor: text("threshold", in: book), question: nil)
        XCTAssertEqual(context.sources.map { $0.page.index }, [0, 0, 1, 2])
    }

    func testQuestionCanRetrieveADistantDistinctTermWithinBudget() throws {
        let book = try makeBook(lines: (0..<9).map { "A sliding window creates sample \($0)." }
                                + ["Overlap determines how many tokens are reused."])
        let result = try ChapterRetrieval.context(book: book, anchor: text("sliding window", in: book),
                                                  question: "What determines overlap?")
        XCTAssertTrue(result.sources.contains { $0.page.index == 9 })
        XCTAssertLessThanOrEqual(result.sources.count, 4)
        XCTAssertTrue(result.sources.dropFirst().allSatisfy { $0.quote.count <= 480 })
    }

    func testRequestPhrasesCannotRetrieveUnrelatedChineseOrEnglishPassages() throws {
        let examples = [
            ("The heater threshold is 12 degrees.", "threshold", "Please explain the threshold.", "Please sign the receipt."),
            ("暖风机的阈值为12度。", "阈值", "麻烦帮忙说明一下阈值。", "麻烦帮忙签收快递。")
        ]
        for (body, word, question, unrelated) in examples {
            let book = try makeBook(lines: [body, unrelated, "采购记录。"])
            let result = try ChapterRetrieval.context(book: book, anchor: text(word, in: book), question: question)
            XCTAssertEqual(result.sources.map(\.quote), [word, body])
        }
    }

    func testSingleNewQuestionWordMustBeDistinctiveToRetrieveWithoutOtherContext() throws {
        let book = try makeBook(lines: [
            "Heater threshold is measured daily.", "Room dimensions.", "Room sketches.", "Room capacity.",
            "Hysteresis prevents switching too often.", "电容储存电荷。"
        ])
        let anchor = try text("threshold", in: book)
        for (question, pages) in [
            ("Which room?", [0, 0]), ("What is hysteresis?", [0, 0, 4]), ("请说明电容。", [0, 0, 5])
        ] {
            let result = try ChapterRetrieval.context(book: book, anchor: anchor, question: question)
            XCTAssertEqual(result.sources.map { $0.page.index }, pages, question)
        }
    }
}
