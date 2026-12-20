import CoreGraphics
import Darwin
import Foundation

enum LibraryCover: Sendable {
    case page(CGImage)
    case blank
    case unavailable
    case retry

    var image: CGImage? {
        if case .page(let image) = self { return image }
        return nil
    }

    /// 进度和封面独立加载。副本失效时不再用旧记录提示续读，仍可返回已打开的书。
    func progress(saved: ShelfProgress?, currentPage: Int? = nil) -> ShelfProgress? {
        if let currentPage { return .page(currentPage) }
        if case .unavailable = self { return .unavailable }
        return saved
    }
}

/// 单独串行绘制，翻页、换书和保存书单无需等待缩略图。
actor LibraryCoverRenderer {
    func render(_ file: URL, verifying id: String? = nil, version: LibrarySourceVersion? = nil) -> LibraryCover {
        guard !Task.isCancelled, let expected = version ?? LibrarySourceVersion(file),
              let handle = expected.open(file) else { return .retry }
        if let id {
            guard let actual = try? BookLibrary.digest(handle) else { return .retry }
            guard actual == id else { return .unavailable }
        }
        guard !Task.isCancelled, let provider = expected.provider(for: handle),
              let document = CGPDFDocument(provider) else { return .retry }
        guard !document.isEncrypted, document.isUnlocked, document.allowsCopying,
              let page = document.page(at: 1) else { return .unavailable }
        let crop = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
        guard !crop.isEmpty, crop.width.isFinite, crop.height.isFinite else { return .retry }

        let rotated = page.rotationAngle % 180 != 0
        let visible = CGRect(x: 0, y: 0, width: rotated ? crop.height : crop.width,
                             height: rotated ? crop.width : crop.height)
        let scale = 512 / max(visible.width, visible.height)
        guard scale.isFinite else { return .retry }
        let width = max(1, Int((visible.width * scale).rounded()))
        let height = max(1, Int((visible.height * scale).rounded()))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard !Task.isCancelled, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .retry }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        // PDF 绘制变换只自动缩小。先按原尺寸定位和旋转，再统一缩放，避免小页面露出裁剪框外的内容。
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: visible, rotate: 0, preserveAspectRatio: true))
        context.clip(to: crop)
        context.drawPDFPage(page)
        guard !Task.isCancelled, let data = context.data else { return .retry }
        // 首页全白时显示书名，不继续翻到正文。白底不透明像素的四个分量均为 255。
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt32.self), count: width * height)
        guard pixels.contains(where: { $0 != UInt32.max }) else { return .blank }
        guard let image = context.makeImage() else { return .retry }
        return .page(image)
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

    /// 排队期间目录或副本可能变化。从书库根目录开始拒绝链接，并核对实际打开的文件。
    fileprivate func open(_ file: URL) -> FileHandle? {
        let folder = file.deletingLastPathComponent()
        let root = folder.deletingLastPathComponent()
        let directory = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return nil }
        defer { Darwin.close(directory) }
        let relative = folder.lastPathComponent + "/" + file.lastPathComponent
        let fd = openat(directory, relative, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var status = stat()
        guard fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              status.st_ino == number, status.st_size == size, LibrarySourceVersion(file) == self else { return nil }
        return handle
    }

    /// 让 Core Graphics 直接按需读取校验过的句柄。pread 不受计算书籍身份后文件偏移量的影响。
    fileprivate func provider(for handle: FileHandle) -> CGDataProvider? {
        guard let length = off_t(exactly: size) else { return nil }
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, offset, count in
                guard let info else { return 0 }
                let file = Unmanaged<FileHandle>.fromOpaque(info).takeUnretainedValue()
                var read = 0
                while read < count {
                    let n = pread(file.fileDescriptor, buffer.advanced(by: read), count - read, offset + off_t(read))
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { break }
                    read += n
                }
                return read
            },
            releaseInfo: { info in
                if let info { Unmanaged<FileHandle>.fromOpaque(info).release() }
            }
        )
        let retained = Unmanaged.passRetained(handle)
        guard let provider = CGDataProvider(directInfo: retained.toOpaque(), size: length, callbacks: &callbacks)
        else { retained.release(); return nil }
        return provider
    }
}

final class CachedLibraryCover {
    let version: LibrarySourceVersion
    let cover: LibraryCover

    init(version: LibrarySourceVersion, cover: LibraryCover) {
        self.version = version
        self.cover = cover
    }
}

extension BookLibrary {
    private func coverSource(_ id: String) -> (url: URL, version: LibrarySourceVersion)? {
        guard let url = try? localSource(for: id), let version = LibrarySourceVersion(url) else { return nil }
        return (url, version)
    }

    func cover(for book: ShelfBook) async -> LibraryCover {
        guard !Task.isCancelled else { return .retry }
        let key = book.id as NSString
        guard let source = coverSource(book.id) else {
            covers.removeObject(forKey: key)
            return .unavailable
        }
        if let cached = covers.object(forKey: key), cached.version == source.version { return cached.cover }
        // 旧书目及副本发生变化时才补做内容校验，渲染期间不占用书库 actor。
        let checkID = source.version == book.sourceVersion ? nil : book.id
        let result = await renderCover(source.url, checkID, source.version)
        guard !Task.isCancelled else { return .retry }
        guard let latest = coverSource(book.id) else { return .unavailable }
        guard latest.version == source.version else { return .retry }
        if case .retry = result { return .retry }
        // 全白、内容身份不符也有稳定结果。文件变化、删除或系统回收后才需重新检查。
        let cost = result.image.map { $0.bytesPerRow * $0.height } ?? 1
        covers.setObject(CachedLibraryCover(version: source.version, cover: result), forKey: key, cost: cost)
        return result
    }
}
