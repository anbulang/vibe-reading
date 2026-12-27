#if DEBUG
import UIKit
import PDFKit

enum SamplePDF {
    @MainActor static func make(pages: Int = 3, outline: Bool = true, map: Bool = false) throws -> Data {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { renderer in
            for index in 0..<pages {
                renderer.beginPage()
                func line(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false) {
                    (string as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                        .font: UIFont(name: bold ? "Georgia-Bold" : "Georgia", size: size)!,
                        .foregroundColor: UIColor.black
                    ])
                }

                let headings = ["A sliding window", "The next token", "Moving the start", "Overlapping examples", "Try a new sequence"]
                let i = min(index, headings.count - 1)
                let firstLines = [
                    "A window moves along a sequence of tokens.",
                    "Each token is a clue about what comes next.",
                    "Keep the length fixed and change the start.",
                    "Compare two groups of four tokens each.",
                    "Start with the sequence K, L, M, N, O, P."
                ]
                let secondLines = [
                    "Each move creates a new training example.",
                    "Read the first row one column at a time.",
                    "Move two places forward, from A to C.",
                    "The first starts at A and the second at B.",
                    "Use four inputs and predict what comes next."
                ]
                let thirdLines = [
                    "Take four tokens and pair each with its successor.",
                    "Seeing A, the model learns to predict B.",
                    "The next four inputs are now C, D, E and F.",
                    "The tokens B, C and D occur in both groups.",
                    "Cover the bottom row before you begin."
                ]
                let tokens = Array(["ABCDE","ABCDE","CDEFG","BCDEF","KLMNO"][i]).map(String.init)
                let cg = renderer.cgContext
                let teal = UIColor(red: 0.03, green: 0.42, blue: 0.44, alpha: 1)
                line("CHAPTER \(min(3, index / 2 + 1))     •     LANGUAGE MODELS", 66, 40, 10, bold: true)
                cg.setLineWidth(0.55)
                cg.setStrokeColor(UIColor.systemGray3.cgColor)
                cg.strokeLineSegments(between: [CGPoint(x: 66,y: 66), CGPoint(x: 546,y: 66)])
                let number = "\(i / 2 + 1).\(i % 2 + 1)"
                if map {
                    // 节号与标题一次绘制，避免提取文字时被拆成两行。
                    line("\(number) \(headings[i])", 66, 100, 26, bold: true)
                } else {
                    (number as NSString).draw(at: CGPoint(x: 66, y: 101), withAttributes: [
                        .font: UIFont(name: "Georgia-Bold", size: 25)!, .foregroundColor: teal
                    ])
                    line(headings[i], 130, 100, 26, bold: true)
                }
                line(firstLines[i], 66, 171, 17)
                line(secondLines[i], 66, 202, 17)
                line(thirdLines[i], 66, 233, 17)
                line("The targets are shifted by one token.", 66, 287, 17)
                for row in 0..<2 {
                    let y = CGFloat(356 + row * 72)
                    line(row == 0 ? "Input" : "Target", 104, y, 16, bold: true)
                    for column in 0..<4 {
                        let x = CGFloat(190 + column * 77)
                        let rect = CGRect(x: x, y: y - 8, width: 61, height: 38)
                        (row == 0 ? UIColor.systemBlue : teal).withAlphaComponent(0.14).setFill()
                        UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()
                        let token = tokens[column + row] as NSString
                        let font = UIFont(name: "Georgia-Bold", size: 17)!
                        let w = token.size(withAttributes: [.font:font]).width
                        token.draw(at: .init(x: rect.midX - w / 2, y: y), withAttributes: [
                            .font:font, .foregroundColor:UIColor.black
                        ])
                        if row == 0 {
                            cg.setStrokeColor(UIColor.darkGray.cgColor)
                            cg.setLineWidth(0.95)
                            let x = rect.midX
                            cg.move(to: .init(x: x, y: y + 35))
                            cg.addLine(to: .init(x: x, y: y + 57))
                            cg.move(to: .init(x: x - 4, y: y + 52))
                            cg.addLine(to: .init(x: x, y: y + 57))
                            cg.addLine(to: .init(x: x + 4, y: y + 52))
                            cg.strokePath()
                        }
                    }
                }
                line("Next-token prediction", 228, 482, 13)
                line("The step between groups", 66, 545, 17, bold: true)
                line("A short stride keeps more overlap.", 66, 584, 17)
                line("A longer stride skips more starting positions.", 66, 615, 17)
                line(i == 4 ? "Try again, moving two places each time." : "Which token will the next group start with?", 66, 665, 16)
                line("\(index + 1)", 304, 747, 13)
                if index == 0 && pages > 1 { continue }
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
        for start in [0, 2, 4] where start < pages {
            let item = PDFOutline()
            item.label = ["第一章  训练样例", "第二章  位置与步长", "第三章  练习与回顾"][start / 2]
            item.destination = PDFDestination(page: doc.page(at: start)!, at: CGPoint(x: 0,y: 792))
            root.insertChild(item, at: root.numberOfChildren)
        }
        guard let result = doc.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }
}
#endif
