import PDFKit
import XCTest
@testable import VibeReading

final class LibraryCoverTests: LibraryTestCase {
    private let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private func pdf(_ name: String, width: CGFloat = 360, height: CGFloat = 480,
                     firstPage: (CGContext, CGRect) -> Void) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: name + ".pdf")
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        let pdf = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &box, nil))
        pdf.beginPDFPage(nil)
        firstPage(pdf, box)
        pdf.endPDFPage()
        pdf.beginPDFPage(nil)
        pdf.setFillColor(blue)
        pdf.fill(box)
        pdf.endPDFPage()
        pdf.closePDF()
        return file
    }

    /// 用独立的 sRGB 位图取样，坐标从页面左下角算起。
    private func rgb(_ image: CGImage, x: CGFloat = 0.5, y: CGFloat = 0.5) throws -> [UInt8] {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let sample = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                             bytesPerRow: 4, space: space, bitmapInfo: info))
        let width = CGFloat(image.width), height = CGFloat(image.height)
        sample.draw(image, in: CGRect(x: -width * x, y: -height * y, width: width, height: height))
        let data = try XCTUnwrap(sample.data).assumingMemoryBound(to: UInt8.self)
        return [data[0], data[1], data[2]]
    }

    func testCoverUsesFirstPageAndPreservesAspectRatio() async throws {
        let file = try pdf("第一册") { context, box in
            context.setFillColor(red)
            context.fill(box)
        }
        let result = await LibraryCoverRenderer().render(file)
        let image = try XCTUnwrap(result)
        XCTAssertEqual(image.width, 384)
        XCTAssertEqual(image.height, 512)
        XCTAssertEqual(try rgb(image), [255, 0, 0])
    }

    func testLargeLandscapeCoverShowsBothEdgesWithoutStretching() async throws {
        let file = try pdf("横向", width: 12000, height: 6000) { context, box in
            context.setFillColor(red)
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: box.height))
            context.setFillColor(blue)
            context.fill(CGRect(x: 10800, y: 0, width: 1200, height: box.height))
        }
        let result = await LibraryCoverRenderer().render(file)
        let image = try XCTUnwrap(result)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 256)
        XCTAssertEqual(try rgb(image, x: 0.05), [255, 0, 0])
        XCTAssertEqual(try rgb(image), [255, 255, 255])
        XCTAssertEqual(try rgb(image, x: 0.95), [0, 0, 255])
    }

    func testRotationAndOffsetCropKeepPrintedTopOnTheRight() async throws {
        let file = try pdf("旋转") { context, box in
            context.setFillColor(blue)
            context.fill(box)
            context.setFillColor(red)
            context.fill(CGRect(x: 40, y: 220, width: 160, height: 160))
        }
        let document = try XCTUnwrap(PDFDocument(url: file))
        let first = try XCTUnwrap(document.page(at: 0))
        first.setBounds(CGRect(x: 40, y: 60, width: 160, height: 320), for: .cropBox)
        first.rotation = 90
        let saved = folder.appending(path: "旋转裁切.pdf")
        XCTAssertTrue(document.write(to: saved))
        let result = await LibraryCoverRenderer().render(saved)
        let image = try XCTUnwrap(result)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 256)
        XCTAssertEqual(try rgb(image, x: 0.1), [0, 0, 255])
        XCTAssertEqual(try rgb(image, x: 0.9), [255, 0, 0])
    }

    func testBlankFirstPageDoesNotShowContentFromTheNextPage() async throws {
        let blank = try pdf("空白") { _, _ in }
        let result = await LibraryCoverRenderer().render(blank)
        XCTAssertNil(result)
    }

    func testInvisibleMarksOutsideCropDoNotAppearOnBlankCover() async throws {
        let file = try pdf("页边") { context, _ in
            context.setFillColor(red)
            context.fill(CGRect(x: 0, y: 0, width: 90, height: 480))
        }
        let document = try XCTUnwrap(PDFDocument(url: file))
        let first = try XCTUnwrap(document.page(at: 0))
        first.setBounds(CGRect(x: 100, y: 10, width: 140, height: 155), for: .cropBox)
        let cropped = folder.appending(path: "裁边.pdf")
        XCTAssertTrue(document.write(to: cropped))
        let image = await LibraryCoverRenderer().render(cropped)
        XCTAssertNil(image)
    }

    func testProtectedPDFDoesNotProduceACover() async throws {
        let file = try sample("保护", pages: 2)
        let document = try XCTUnwrap(PDFDocument(url: file))
        let protected = folder.appending(path: "加密.pdf")
        XCTAssertTrue(document.write(to: protected, withOptions: [
            .ownerPasswordOption: "owner", .userPasswordOption: "reader"
        ]))
        let encrypted = try XCTUnwrap(CGPDFDocument(protected as CFURL))
        XCTAssertTrue(encrypted.isEncrypted)
        let image = await LibraryCoverRenderer().render(protected)
        XCTAssertNil(image)
    }

    func testDamagedOrMissingFileDoesNotPreventRenderingTheNextBook() async throws {
        let file = try sample("普通", pages: 1)
        let missing = folder.appending(path: "已移除.pdf")
        let renderer = LibraryCoverRenderer()
        let absent = await renderer.render(missing)
        XCTAssertNil(absent)
        try Data("damaged PDF".utf8).write(to: missing)
        let damaged = await renderer.render(missing)
        XCTAssertNil(damaged)
        let next = await renderer.render(file)
        XCTAssertNotNil(next)
    }

    func testCancelledRenderDoesNotReturnAPage() async throws {
        let file = try sample("取消", pages: 2)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await LibraryCoverRenderer().render(file)
        }
        let result = await task.value
        XCTAssertNil(result)
    }
}
