import UIKit
import PDFKit

enum SamplePDF {
    @MainActor static func make(pages: Int = 3, outline: Bool = true) throws -> Data {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { renderer in
            for index in 0..<pages {
                renderer.beginPage()
                func line(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false) {
                    (string as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                        .font: UIFont(name: bold ? "Georgia-Bold" : "Georgia", size: size)!,
                        .foregroundColor: UIColor.black
                    ])
                }
                line("CHAPTER \(index < 2 ? 1 : 2)     •     LANGUAGE MODELS", 70, 58, 11, bold: true)
                line("A sliding window", 70, 112, 28, bold: true)
                line("A window moves along a sequence of tokens.", 70, 184, 18)
                line("Each move creates a new training example.", 70, 218, 18)
                line("The targets are shifted by one token.", 70, 306, 18)
                for row in 0..<2 {
                    let y = CGFloat(400 + row * 60)
                    line(row == 0 ? "Input" : "Target", 70, y, 17, bold: true)
                    for column in 0..<4 {
                        let x = CGFloat(176 + column * 73)
                        let rect = CGRect(x: x, y: y - 8, width: 58, height: 38)
                        (row == 0 ? UIColor.systemBlue : .systemTeal).withAlphaComponent(0.16).setFill()
                        UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()
                        line(["A","B","C","D","E"][column + row], x + 22, y, 18, bold: true)
                    }
                }
                line("A short stride keeps more context.", 70, 588, 18)
                line("A longer stride skips positions.", 70, 625, 18)
                line("\(index + 1)", 304, 747, 13)
                let cg = renderer.cgContext
                cg.setStrokeColor(UIColor.gray.cgColor)
                cg.setLineWidth(0.6)
                for p in [CGPoint(x: 72, y: 720), CGPoint(x: 540, y: 720), CGPoint(x: 306, y: 72)] {
                    cg.strokeLineSegments(between: [CGPoint(x:p.x - 5,y:p.y), CGPoint(x:p.x + 5,y:p.y),
                                                   CGPoint(x:p.x,y:p.y - 5), CGPoint(x:p.x,y:p.y + 5)])
                }
                cg.strokeLineSegments(between: [CGPoint(x: 420,y: 720), CGPoint(x: 492,y: 720)])
            }
        }
        guard outline, let source = PDFDocument(data: data) else { return data }
        // 只给已加载的 PDF 加目录再取 dataRepresentation 可能返回未改动的原始字节。
        let doc = PDFDocument()
        for index in 0..<source.pageCount {
            guard let page = source.page(at: index) else { throw CocoaError(.fileReadCorruptFile) }
            doc.insert(page, at: index)
        }
        let root = PDFOutline()
        doc.outlineRoot = root
        for start in [0, 2] where start < pages {
            let item = PDFOutline()
            item.label = start == 0 ? "第一章  训练样例" : "第二章  位置与步长"
            item.destination = PDFDestination(page: doc.page(at: start)!, at: CGPoint(x: 0,y: 792))
            root.insertChild(item, at: root.numberOfChildren)
        }
        guard let result = doc.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }
}
