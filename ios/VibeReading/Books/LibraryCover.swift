import CoreGraphics
import Foundation

/// 单独串行绘制，翻页、换书和保存书单无需等待缩略图。
actor LibraryCoverRenderer {
    func render(_ file: URL, verifying id: String? = nil) -> CGImage? {
        if let id {
            guard !Task.isCancelled, (try? BookLibrary.digest(file)) == id else { return nil }
        }
        guard !Task.isCancelled, let document = CGPDFDocument(file as CFURL),
              !document.isEncrypted, document.isUnlocked, document.allowsCopying,
              let page = document.page(at: 1) else { return nil }
        let crop = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
        guard !crop.isEmpty, crop.width.isFinite, crop.height.isFinite else { return nil }

        let rotated = page.rotationAngle % 180 != 0
        let visible = CGRect(x: 0, y: 0, width: rotated ? crop.height : crop.width,
                             height: rotated ? crop.width : crop.height)
        let scale = 512 / max(visible.width, visible.height)
        guard scale.isFinite else { return nil }
        let width = max(1, Int((visible.width * scale).rounded()))
        let height = max(1, Int((visible.height * scale).rounded()))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard !Task.isCancelled, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        // PDF 绘制变换只自动缩小。先按原尺寸定位和旋转，再统一缩放，避免小页面露出裁剪框外的内容。
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: visible, rotate: 0, preserveAspectRatio: true))
        context.clip(to: crop)
        context.drawPDFPage(page)
        guard !Task.isCancelled, let data = context.data else { return nil }
        // 首页全白时显示书名，不继续翻到正文。白底不透明像素的四个分量均为 255。
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt32.self), count: width * height)
        guard pixels.contains(where: { $0 != UInt32.max }) else { return nil }
        return context.makeImage()
    }
}

/// 书籍导入或打开时已核实内容身份。记住那次的文件版本，避免浏览书库时反复通读大 PDF。
struct LibrarySourceVersion: Codable, Sendable, Equatable {
    let number: UInt64
    let size: UInt64
    let modified: Date

    init?(_ file: URL) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let number = attrs[.systemFileNumber] as? NSNumber,
              let size = attrs[.size] as? NSNumber, let modified = attrs[.modificationDate] as? Date else { return nil }
        self.number = number.uint64Value
        self.size = size.uint64Value
        self.modified = modified
    }
}

final class CachedLibraryCover {
    let version: LibrarySourceVersion
    let image: CGImage

    init(version: LibrarySourceVersion, image: CGImage) {
        self.version = version
        self.image = image
    }
}

extension BookLibrary {
    private func coverSource(_ id: String) -> (url: URL, version: LibrarySourceVersion)? {
        guard let url = try? localSource(for: id), let version = LibrarySourceVersion(url) else { return nil }
        return (url, version)
    }

    func cover(for book: ShelfBook) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = book.id as NSString
        guard let source = coverSource(book.id) else {
            covers.removeObject(forKey: key)
            return nil
        }
        if let cached = covers.object(forKey: key), cached.version == source.version { return cached.image }
        // 旧书目及副本发生变化时才补做内容校验，渲染期间不占用书库 actor。
        let checkID = source.version == book.sourceVersion ? nil : book.id
        guard let image = await renderCover(source.url, checkID), !Task.isCancelled,
              coverSource(book.id)?.version == source.version else { return nil }
        covers.setObject(CachedLibraryCover(version: source.version, image: image), forKey: key,
                         cost: image.bytesPerRow * image.height)
        return image
    }
}
