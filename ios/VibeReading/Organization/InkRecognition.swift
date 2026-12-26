import PencilKit
import Vision

enum InkRecognition {
    static func recognize(_ copy: InkAttachment) async throws -> String? {
        try await recognize(copy) { image in
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = [.init(identifier: "zh-Hans"), .init(identifier: "en-US")]
            return try await request.perform(on: image).compactMap { $0.topCandidates(1).first?.string }
        }
    }

    static func recognize(_ copy: InkAttachment,
                          reading: @Sendable (CGImage) async throws -> [String]) async throws -> String? {
        try Task.checkCancellation()
        guard let image = render(copy) else { return nil }
        do {
            let lines = try await reading(image)
            try Task.checkCancellation()
            let text = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: "\n")
            return text.isEmpty ? nil : text
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    // 只从该组的彩色副本渲染，绝不截取整页。以白底合成，长边最多 2048 像素。
    private static func render(_ copy: InkAttachment) -> CGImage? {
        guard copy.valid, let drawing = try? PKDrawing(data: copy.drawingData),
              !drawing.bounds.isEmpty, !drawing.bounds.isInfinite else { return nil }
        let box = drawing.bounds.insetBy(dx: -6, dy: -6)
        let scale = min(4, 2048 / max(box.width, box.height))
        #if canImport(UIKit)
        var source: CGImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            source = drawing.image(from: box, scale: scale).cgImage
        }
        #else
        let source = drawing.image(from: box, scale: scale).cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        guard let source, let context = CGContext(data: nil, width: source.width, height: source.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.draw(source, in: rect)
        return context.makeImage()
    }
}
