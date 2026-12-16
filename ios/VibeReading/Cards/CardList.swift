import SwiftUI

struct CardList: View {
    let session: ReaderSession
    let wide: Bool
    var body: some View {
        let cards = session.chapterItems
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Text("本章卡片").font(.title3.bold())
                Text("\(cards.count)").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .foregroundStyle(.secondary).background(.quaternary, in: Capsule())
                Spacer()
                Button { session.showsSidebar = false } label: {
                    Image(systemName: "xmark").font(.callout.bold()).frame(width: 44, height: 44)
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel("收起卡片").accessibilityIdentifier("cards.close")
            }
            .padding(.leading, 20).padding(.trailing, 8).frame(height: 64)
            if cards.isEmpty {
                ContentUnavailableView("还没有卡片", systemImage: "rectangle.stack",
                                       description: Text("用笔点选文字，或用手指长按。\n选择「标记」或「解释」后会保存在这里。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(cards) { card in
                            row(card)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 36)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .disabled(session.tools.activity == .drawing)
    }

    private func row(_ card: ReadingCard) -> some View {
        let tint = Color(uiColor: card.highlight?.color ?? .systemBlue)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: card.highlight == nil ? "sparkles" : "highlighter").foregroundStyle(tint)
                Text("第 \(card.source.page.index + 1) 页").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button {
                    if !wide { session.showsSidebar = false }
                    session.controller?.go(to: card.source)
                } label: {
                    Image(systemName: "arrow.up.right").font(.callout.weight(.medium)).frame(width: 44,height: 44)
                }
                .accessibilityLabel("回到原文").accessibilityIdentifier("card.source")
            }
            Button {
                session.activeCardID = card.id
            } label: {
                Text(card.source.title).multilineTextAlignment(.leading)
                    .lineSpacing(4).padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { Capsule().fill(tint).frame(width: 4) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("card." + card.id.uuidString)
            if card.source.text?.needsReview == true {
                Label("请核对原文", systemImage: "text.magnifyingglass").font(.caption).foregroundStyle(.orange)
            }
            if session.activeCardID == card.id {
                Button("收起解释") { session.activeCardID = nil }.font(.subheadline).frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 18)
        .background(Color(uiColor: .systemBackground), in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.quaternary, lineWidth: 0.6))
        .shadow(color: .black.opacity(0.03), radius: 4, y: 2)
    }
}
