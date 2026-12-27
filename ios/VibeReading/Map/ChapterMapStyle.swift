import SwiftUI

/// 外观由当前任务决定。缩放只改变文字密度，不替换原卡或线索。
struct ChapterMapStyle {
    let guided: Bool
    let scheme: ColorScheme

    var paper: Color { color(0xFFFFFF, 0x222E3F) }
    var canvas: Color { guided ? color(0xF3F7FF, 0x10192A) : color(0xF3F9FB, 0x101C23) }
    var title: Color { guided ? color(0x19274A, 0xEDF3FF) : color(0x112130, 0xF0F7FA) }
    var secondary: Color { color(0x526379, 0xB5C6D6) }
    var pencil: Color { color(0x2464ED, 0x75B6FF) }

    private func color(_ light: Int, _ dark: Int) -> Color {
        let rgb = scheme == .dark ? dark : light
        return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    struct Branch {
        let trunk: Color
        let line: Color
        let ink: Color
    }

    /// 按原书的顶层小节分配色彩，子节沿用父级。折叠和拖动不改变颜色。
    func branches(in map: ChapterMap) -> [ChapterMap.SectionKey: Branch] {
        let palette = [
            (line: color(0xF79A36, 0xFFB469), ink: color(0xA24A08, 0xFFC885)),
            guided ? (line: color(0x499DF5, 0x69BCFF), ink: color(0x205FAD, 0x94CDFF))
                   : (line: color(0x45A47D, 0x61CAA1), ink: color(0x146747, 0x8AE2BD)),
            (line: color(0x91ACBD, 0x84A2BC), ink: color(0x445E79, 0xB7D6E9)),
            (line: color(0xCF8262, 0xEB9975), ink: color(0x934423, 0xFFBEA4)),
            (line: color(0x4A9FA9, 0x5CC1CF), ink: color(0x216775, 0x9CDCE3))
        ]
        var roots = 0
        var byID: [String: Branch] = [:]
        var result: [ChapterMap.SectionKey: Branch] = [:]
        for section in map.sections {
            let tone: Branch
            if let parent = section.parentID, let inherited = byID[parent] {
                tone = inherited
            } else {
                let (line, ink) = palette[roots % palette.count]
                // 共用中间通道的后续主干淡一些，避免与跨节关系争抢注意力。
                tone = Branch(trunk: roots < 2 ? line : line.mix(with: canvas, by: 0.47), line: line, ink: ink)
                roots += 1
            }
            byID[section.id] = tone
            result[section.key] = tone
        }
        return result
    }

    struct Relation {
        enum Marker { case dot, arrow }
        let owner: String
        let ink: Color
        let line: StrokeStyle
        let start, end: Marker
    }

    func ink(for origin: ChapterMap.Relation.Origin) -> Color {
        switch origin {
        case .manual: color(0x00736F, 0x64DDD1)
        case .suggested: color(0x7535B5, 0xD3A2FF)
        case .accepted: color(0x1A56B4, 0x85BEFF)
        }
    }

    func relation(_ link: ChapterMapLayout.Relation, level: ChapterMapPresentation) -> Relation {
        .init(owner: level.relationOrigin(link.origin), ink: ink(for: link.origin),
              line: .init(lineWidth: guided ? 1.8 : 2, lineCap: .round, lineJoin: .round,
                          dash: link.origin == .suggested ? [6, 5] : []),
              start: .dot, end: link.directed ? .arrow : .dot)
    }
}

extension ChapterMapReview {
    func relationLabel(_ link: ChapterMapLayout.Relation, guide: OutputGuide?) -> String {
        guard let guide else { return relationLabel(link) }
        return "\(link.origin.mapLabel) · \(link.kind.reading) · 甲，\(guide.spokenClue(link.from)) · 乙，\(guide.spokenClue(link.to))"
    }
}
