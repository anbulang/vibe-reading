import SwiftUI

struct LibraryRenameView: View {
    let book: ShelfBook
    let code: String?
    let session: ReaderSession
    let didSave: ([ShelfBook]) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var title: String
    @State private var cover: CGImage?
    @State private var saving = false
    @State private var failure: String?

    init(book: ShelfBook, code: String?, session: ReaderSession, didSave: @escaping ([ShelfBook]) -> Void) {
        self.book = book
        self.code = code
        self.session = session
        self.didSave = didSave
        _title = State(initialValue: book.title)
    }

    var body: some View {
        Form {
            Section {
                TextField("书名", text: $title)
                    .focused($focused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier("library.title")
            } header: {
                HStack(spacing: 14) {
                    LibraryBookCover(book: book, image: cover, compact: true)
                        .frame(width: 60, height: 80)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                        if let code { Text(code).font(.caption.monospaced()) }
                    }
                }
                .textCase(nil)
                .padding(.bottom, 10)
            } footer: {
                Text("只更改书库中显示的书名，原始 PDF 文件名不变。")
            }
        }
        .navigationTitle("重命名书籍")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.accessibilityIdentifier("library.rename.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView("正在保存…")
                } else {
                    Button("保存", action: save)
                        .disabled(book.newTitle(title) == nil)
                        .accessibilityIdentifier("library.rename.save")
                }
            }
        }
        .disabled(saving)
        .onAppear { focused = true }
        .task(id: book.id) {
            let result = await session.library.cover(for: book)
            if !Task.isCancelled { cover = result.image }
        }
        .alert("未能重命名", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("知道了", role: .cancel) { focused = true }
        } message: { Text(failure ?? "") }
    }

    private func save() {
        guard !saving, let name = book.newTitle(title) else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                didSave(try await session.renameBook(book, to: name))
                dismiss()
            } catch is CancellationError { }
            catch { failure = LibraryEditError.message(for: error) }
        }
    }
}
