import SwiftUI

struct CloudDisclosure: View {
    let root: String
    let model: String
    var selectionOnly = false
    var chapterUnconfirmed = false
    var showFixtureNotice = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("接收方  \(root) · \(model)").font(.headline)
                .accessibilityIdentifier("cloud.receiver")
            if selectionOnly {
                Text("**本次发送**　更换密钥后，仅发送原问题、原选段、书名、可用作者、章名和页码。不附其他段落和以往问答。")
            } else {
                Text("**发送内容**　书名、可用作者、章名、页码、选段和本章相关段落。追问时还会发送问题和本卡相关的已发送对话。")
            }
            Text("选段会完整发送，最多 3000 字。选中整个短章就会发送整章。")
                .accessibilityIdentifier("cloud.selectionScope")
            if chapterUnconfirmed {
                Text("本次章界未确认，不附章名或补充段落。")
            }
            Text("**原卡对话不发送**　原始 PDF、其他卡片、备注、未发送的草稿、笔迹、附件和录制内容。")
                .accessibilityIdentifier("cloud.localScope")
            Text("所有书籍共用这项原卡授权。章末整理需单独授权。书名可能来自文件名或本机改名，作者取自 PDF 信息。服务可能按用量计费。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            #if DEBUG
            if showFixtureNotice && DebugFixture.current != nil {
                Text("隔离样书，仅在内存中演练，不联网。请勿输入个人密钥。").foregroundStyle(.orange)
            }
            #endif
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CloudConfirmationView: View {
    let session: ReaderSession
    @State private var configuring = false
    @State private var errorMessage: String?

    var body: some View {
        if let prompt = session.cloudConfirmation {
            Form {
                Section {
                    CloudDisclosure(root: prompt.root, model: prompt.model, selectionOnly: prompt.selectionOnly,
                                    chapterUnconfirmed: prompt.source.needsReview)
                    if prompt.action == .explain {
                        Button(prompt.service == nil ? "前往设置填写 API 密钥" : "设置", systemImage: "gearshape") {
                            configuring = true
                        }
                        .accessibilityIdentifier("cloud.configure")
                    }
                }
                Section {
                    Text(prompt.source.anchor.quote).font(.system(.body, design: .serif))
                    if prompt.source.anchor != prompt.selected {
                        Text("当前选段已调整，本次使用上面的原选段。").foregroundStyle(.orange)
                    }
                    if let question = prompt.question { Text(question) }
                } header: {
                    Text("\(prompt.bookTitle) · 第 \(prompt.source.anchor.page.index + 1) 页")
                }
                Section {
                    Button(confirmTitle(prompt)) { confirm(prompt) }
                        .disabled(prompt.service == nil)
                        .accessibilityIdentifier("cloud.confirm")
                    if prompt.canUseLocal {
                        Button("原卡仅在本机使用") {
                            do { try session.useLocalOnly(prompt) }
                            catch {
                                session.refreshCloudConfirmation(prompt)
                                errorMessage = "本次已停止发送，请重试保存「原卡仅在本机使用」。"
                            }
                        }
                        .accessibilityIdentifier("cloud.local")
                    }
                }
            }
            .navigationTitle("确认发送")
            .navigationBarBackButtonHidden()
            .toolbar(.visible, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { session.cloudConfirmation = nil }.accessibilityIdentifier("cloud.cancel")
                }
            }
            .sheet(isPresented: $configuring) {
                ManagementWindow {
                    ReaderSettingsView(settings: session.cloudSettings) { session.refreshCloudConfirmation(prompt) }
                }
            }
            .alert("请核对 AI 与模型设置", isPresented: .init(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func confirmTitle(_ prompt: CloudConfirmation) -> String {
        switch prompt.action {
        case .explain: "开启并解释这段"
        case .draft: "确认发送这份草稿"
        case .retry: prompt.question == nil ? "重新解释原选段" : "重发原问题和选段"
        }
    }

    private func confirm(_ prompt: CloudConfirmation) {
        do { try session.confirmCloud(prompt) }
        catch { errorMessage = (error as? CloudError ?? .storage).message }
    }
}
