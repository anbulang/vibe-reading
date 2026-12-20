import CoreGraphics
import Foundation

/// 单独串行绘制，翻页、换书和保存书单无需等待缩略图。
actor LibraryCoverRenderer {
    func render(_ file: URL) -> CGImage? {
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
