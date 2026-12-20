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
        return session.record.cards.items.filter {
            $0.source.page.bookID == copy.page.bookID && chapter.pages.contains($0.source.page.index)
        }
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
                Text(previous != nil ? "对比手写" : choosing ? "加入已有卡片" : "已选 \(session.attachmentStrokeCount) 笔")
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
                destination(target)
                if let previous {
                    save("替换这份手写", .replace(target.id, previous.id, copy))
                        .buttonStyle(.borderedProminent)
                } else {
                    save("复制到这张卡", .append(target.id, copy))
                        .buttonStyle(.borderedProminent)
                    if !target.attachments.isEmpty { replacements(for: target) }
                }
            } else if choosing {
                targets
            } else {
                let suggestion = session.quickCopyTarget
                if let suggestion {
                    save("复制到" + suggestion.label, .append(suggestion.id, copy), suggestion: suggestion)
                        .buttonStyle(.borderedProminent)
                }
                HStack(spacing: 10) {
                    if suggestion == nil {
                        save("生成卡片", .create(copy)).buttonStyle(.borderedProminent)
                    } else {
                        save("生成卡片", .create(copy)).buttonStyle(.bordered)
                    }
                    Button { choosing = true; failed = false } label: {
                        Text(suggestion == nil ? "加入已有卡片" : "换一张")
                            .frame(maxWidth: .infinity, minHeight: 34)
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

    private func destination(_ card: ReadingCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = card.customTitle { Text(title).font(.headline).lineLimit(1) }
            Text("第 \(card.source.page.index + 1) 页 · \(card.source.title)")
                .font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
            if let ordinal = occurrence(of: card) {
                Text("本页相似摘录第 \(ordinal) 处").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func occurrence(of card: ReadingCard) -> Int? {
        guard let text = card.source.text else { return nil }
        let label = AttachmentTarget(card).label
        let matches = cards.filter { $0.source.page == text.page && AttachmentTarget($0).label == label }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == card.id }) else { return nil }
        return index + 1
    }

    private var targets: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(cards) { card in
                    Divider()
                    Button {
                        if card.id != session.focusedCardID { session.focus(on: nil) }
                        cardID = card.id
                        failed = false
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                destination(card)
                                if let first = card.attachments.first { InkPreview(copy: first, height: 40) }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("attachment.target")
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
                    .accessibilityIdentifier("attachment.compare")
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

    private func save(_ label: String, _ change: AttachmentChange, suggestion: AttachmentTarget? = nil) -> some View {
        Button {
            Task {
                if session.saveFailed { await session.retry() }
                do {
                    try await session.commitAttachment(change, suggestion: suggestion)
                    session.notice("手写已保存到卡片")
                } catch { failed = true }
            }
        } label: {
            Text(label).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .accessibilityIdentifier(suggestion == nil ? "attachment.save" : "attachment.quickCopy")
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
                    session.focus(on: nil)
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
