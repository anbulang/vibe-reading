import SwiftUI
import PencilKit

struct AttachmentPane: View {
    let session: ReaderSession
    let copy: InkAttachment
    @State private var choosing = false
    @State private var cardID: UUID?
    @State private var replaceID: UUID?
    @State private var failed = false

    private var cards: [ReadingCard] {
        guard let chapter = session.book?.chapters.first(where: { $0.pages.contains(copy.page.index) }) else { return [] }
        return session.record.cards.items.filter { chapter.pages.contains($0.source.page.index) }
    }
    private var target: ReadingCard? { cards.first { $0.id == cardID } }
    private var previous: InkAttachment? { target?.attachments.first { $0.id == replaceID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if choosing {
                    Button(action: back) {
                        Image(systemName: "chevron.left").frame(width: 38, height: 44)
                    }.accessibilityLabel("返回")
                }
                Text(previous != nil ? "对比手写" : choosing ? "加入已有卡片" : "已圈选手写")
                    .font(.headline)
                Spacer()
                Button("取消") { session.cancelAttachment() }.frame(minHeight: 44)
            }
            if let previous {
                Text("原附件").font(.subheadline).foregroundStyle(.secondary)
                InkPreview(copy: previous, height: 82)
                Text("本次圈选").font(.subheadline).foregroundStyle(.secondary)
            }
            InkPreview(copy: copy, height: choosing ? 82 : 106)
            if failed {
                Label("未保存，原附件保持不变。请重试。", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if session.attachmentSaving {
                ProgressView("正在保存…").frame(maxWidth: .infinity, minHeight: 44)
            } else if let target {
                Text(target.customTitle ?? target.source.title).font(.subheadline).lineLimit(2)
                if let previous {
                    save("更新到卡片", .replace(target.id, previous.id, copy))
                } else {
                    save(target.attachments.isEmpty ? "加入这张卡片" : "追加手写附件", .append(target.id, copy))
                    if !target.attachments.isEmpty { replacements(for: target) }
                }
            } else if choosing {
                targets
            } else {
                HStack(spacing: 10) {
                    save("生成卡片", .create(copy))
                    Button { choosing = true; failed = false } label: {
                        Text("加入已有卡片").frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .disabled(cards.isEmpty)
                }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
        .frame(idealWidth: 382, maxWidth: 420)
        .disabled(session.attachmentSaving)
        .interactiveDismissDisabled(session.attachmentSaving)
        .presentationCompactAdaptation(.popover)
    }

    private var targets: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(cards) { card in
                    Divider()
                    Button {
                        cardID = card.id
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("第 \(card.source.page.index + 1) 页").font(.caption).foregroundStyle(.secondary)
                                if let title = card.customTitle { Text(title).font(.headline).lineLimit(1) }
                                Text(card.source.title).lineLimit(2).multilineTextAlignment(.leading)
                                if let first = card.attachments.first { InkPreview(copy: first, height: 40) }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .frame(height: min(248, CGFloat(cards.count * 100)))
    }

    private func replacements(for target: ReadingCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("或选择要替换的附件").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                ForEach(target.attachments) { attachment in
                    Button {
                        failed = false
                        replaceID = attachment.id
                    } label: {
                        HStack {
                            InkPreview(copy: attachment, height: 56)
                            Label("对比", systemImage: "arrow.left.arrow.right")
                        }.contentShape(Rectangle())
                    }
                }
            }
            .frame(height: min(170, CGFloat(target.attachments.count * 68)))
        }
    }

    private func back() {
        failed = false
        if replaceID != nil { replaceID = nil }
        else if cardID != nil { cardID = nil }
        else { choosing = false }
    }

    private func save(_ label: String, _ change: AttachmentChange) -> some View {
        Button {
            Task {
                if session.saveFailed { await session.retry() }
                do {
                    try await session.commitAttachment(change)
                    session.notice("手写已保存到卡片")
                } catch { failed = true }
            }
        } label: {
            Text(failed ? "重试" : label).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("attachment.save")
    }
}

struct InkPreview: View {
    let copy: InkAttachment
    let height: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit().padding(6) }
            else { Image(systemName: "pencil.line").foregroundStyle(.gray) }
        }
        .frame(maxWidth: .infinity).frame(height: height)
        .background(.white, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.gray.opacity(0.16)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(copy.page.index + 1) 页手写副本")
        .task(id: copy.drawingData) {
            image = nil
            guard let drawing = try? PKDrawing(data: copy.drawingData) else { return }
            image = Self.thumbnail(of: drawing)
        }
    }

    static func thumbnail(of drawing: PKDrawing) -> UIImage? {
        guard !drawing.bounds.isEmpty else { return nil }
        let box = drawing.bounds.insetBy(dx: -6, dy: -6)
        let scale = min(4, 880 / max(box.width, box.height))
        // 白底副本与 PDF 画布使用相同的墨色，不改变卡片其余部分的外观。
        var thumbnail: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            thumbnail = drawing.image(from: box, scale: scale)
        }
        return thumbnail
    }
}

struct CardAttachments: View {
    let session: ReaderSession
    let card: ReadingCard
    let wide: Bool

    var body: some View {
        ForEach(card.attachments) { ink in
            HStack(spacing: 4) {
                Button {
                    if !wide { session.showsSidebar = false }
                    session.controller?.go(to: .ink(ink.page, ink.region))
                } label: {
                    InkPreview(copy: ink, height: 84)
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "arrow.up.right").font(.caption).padding(6).foregroundStyle(.blue)
                        }
                        .contentShape(Rectangle())
                }
                .accessibilityHint("跳到原页手写位置")
                .buttonStyle(.plain)
                if card.canRemoveAttachment {
                    Menu {
                        Button("移除手写附件", systemImage: "minus.circle", role: .destructive) {
                            session.removeAttachment(ink.id, from: card.id)
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .disabled(!session.canManageCards)
                    .accessibilityLabel("手写附件操作")
                    .accessibilityIdentifier("attachment.actions")
                }
            }
        }
    }
}
