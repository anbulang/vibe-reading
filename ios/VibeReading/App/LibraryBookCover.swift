import SwiftUI

/// 固定展示区，首页到达后书名和操作按钮无需重新排版。
struct LibraryBookCover: View {
    let book: ShelfBook
    let image: CGImage?
    let compact: Bool

    var body: some View {
        Color.clear
            .aspectRatio(0.75, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .modifier(CoverEdges(compact: compact))
                } else {
                    placeholder
                        .modifier(CoverEdges(compact: compact))
                }
            }
            .frame(maxWidth: compact ? 60 : 222)
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        let color = Self.colors[(book.id.first?.hexDigitValue ?? 0) % Self.colors.count]
        return LinearGradient(colors: [color, color.mix(with: .black, by: 0.25)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.13)).frame(width: compact ? 4 : 9)
            }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: compact ? 5 : 11) {
                    Image(systemName: "book.closed").font(compact ? .caption2 : .body)
                    Text(book.title)
                        .font(compact ? .caption2.weight(.semibold) : .headline)
                        .lineLimit(compact ? 3 : 5)
                        .multilineTextAlignment(.leading)
                }
                .foregroundStyle(.white)
                .dynamicTypeSize(...DynamicTypeSize.large)
                .padding(.leading, compact ? 10 : 20)
                .padding(.trailing, compact ? 5 : 14)
                .padding(.vertical, compact ? 8 : 18)
            }
    }

    private static let colors = [
        Color(red: 0.20, green: 0.32, blue: 0.48),
        Color(red: 0.13, green: 0.40, blue: 0.37),
        Color(red: 0.55, green: 0.28, blue: 0.22),
        Color(red: 0.38, green: 0.30, blue: 0.49)
    ]
}

private struct CoverEdges: ViewModifier {
    let compact: Bool

    func body(content: Content) -> some View {
        let edge = RoundedRectangle(cornerRadius: compact ? 3 : 6, style: .continuous)
        content
            .clipShape(edge)
            .overlay { edge.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.13), radius: compact ? 2 : 5, y: compact ? 1 : 3)
    }
}
