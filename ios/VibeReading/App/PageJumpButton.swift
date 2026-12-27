import SwiftUI

struct PageJumpButton: View {
    let session: ReaderSession
    let book: Book
    let compact: Bool
    @State private var presented = false

    private var available: Bool {
        session.canNavigate && session.attachmentPreview == nil && book.pageCount > 0
    }

    var body: some View {
        let page = session.page + 1
        let label = "\(page) / \(book.pageCount)"
        Button {
            guard available else { return }
            session.controller?.view.window?.endEditing(true)
            session.controller?.selection.cancel()
            presented = true
        } label: {
            HStack(spacing: 5) {
                Text("\(page)").foregroundStyle(Color.accentColor)
                if !compact {
                    Text("/ \(book.pageCount)").foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.weight(.medium).monospacedDigit())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .padding(.horizontal, compact ? 0 : 9)
            .frame(minWidth: 44, minHeight: 32)
            .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 8))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityLabel(label)
        .accessibilityHint("跳转到指定 PDF 页码")
        .accessibilityIdentifier("reader.page")
        #if DEBUG
        .accessibilityValue(DebugFixture.scrollMarker(session))
        #endif
        .popover(isPresented: $presented) {
            PageJumpForm(book: book, current: page) { index in
                guard available, session.book?.id == book.id,
                      let reader = session.controller, reader.bookID == book.id else { return }
                reader.go(toPage: index)
                presented = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}

private struct PageJumpForm: View {
    let book: Book
    let current: Int
    let jump: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var input = ""

    var body: some View {
        let index = book.pageIndex(for: input)
        VStack(alignment: .leading, spacing: 10) {
            Text("跳转到页码").font(.headline)
            TextField("当前第 \(current) 页", text: $input)
                .font(.title3.monospacedDigit())
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.go)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel("目标页码")
                .accessibilityIdentifier("page.input")
            Group {
                if let index, let chapter = book.chapter(containing: index) {
                    Text(chapter.title).lineLimit(2)
                        .accessibilityIdentifier("page.chapter")
                } else if !input.isEmpty && index == nil {
                    Text("请输入 1 到 \(book.pageCount) 之间的整数")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("page.error")
                } else {
                    Text("PDF 共 \(book.pageCount) 页")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { dismiss() } label: {
                    Text("取消")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("page.cancel")
                Spacer()
                Button("跳转", action: submit)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(index == nil)
                    .accessibilityIdentifier("page.go")
            }
        }
        .padding(20)
        .frame(idealWidth: 300, maxWidth: 340)
        .onAppear { focused = true }
    }

    private func submit() {
        guard let index = book.pageIndex(for: input) else {
            focused = true
            return
        }
        jump(index)
    }
}
