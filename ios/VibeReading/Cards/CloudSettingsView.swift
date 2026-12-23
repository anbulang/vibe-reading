import SwiftUI

private struct CloudDisclosure: View {
    let root: String
    let model: String
    var selectionOnly = false
    var chapterUnconfirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("接收方  \(root) · \(model)").font(.headline)
                .accessibilityIdentifier("cloud.receiver")
            if selectionOnly {
                Text("更换密钥后，本次只发原问题、原选段、书名、可用作者、章名和页码。不附其他段落和以往问答。")
            } else {
                Text("开启后适用于本机各本书。发送书名、可用作者、章名、页码、选段和本章相关段落。追问还会发送问题和本卡相关的已发送对话。")
            }
            Text("选段会完整发送，最多 3000 字。选中整个短章就会发送整章。")
                .accessibilityIdentifier("cloud.selectionScope")
            if chapterUnconfirmed {
                Text("本次章界未确认，不附章名或补充段落。")
            }
            Text("书名可能来自导入文件名或本机改名，作者取自 PDF 的作者字段。服务可能按用量计费。")
            Text("原文件、其他卡、备注、未发送的草稿、笔迹、附件和录制内容留在 iPad。")
                .foregroundStyle(.secondary)
            #if DEBUG
            if DebugFixture.current != nil {
                Text("隔离样书，仅在内存中演练，不联网。请勿输入个人密钥。").foregroundStyle(.orange)
            }
            #endif
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CloudSettingsView: View {
    let settings: CloudSettings
    // 首次说明内的配置只负责保存，回到说明后再由读者选择。
    let didSave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var root: String
    @State private var model: String
    @State private var key = ""
    @State private var deleting: CloudService?
    @State private var errorMessage: String?
    private enum Field { case root, model, key }
    @FocusState private var editing: Field?

    init(settings: CloudSettings, didSave: (() -> Void)? = nil) {
        self.settings = settings
        self.didSave = didSave
        _root = State(initialValue: settings.root)
        _model = State(initialValue: settings.model)
    }

    private var changed: Bool { root != settings.root || model != settings.model || !key.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                if didSave == nil { authorization }
                Section {
                    TextField("HTTPS 服务根地址", text: $root)
                        .focused($editing, equals: .root)
                        .keyboardType(.URL).accessibilityIdentifier("cloud.root")
                    TextField("模型", text: $model)
                        .focused($editing, equals: .model)
                        .accessibilityIdentifier("cloud.model")
                    SecureField(settings.hasKey ? "输入新密钥可更换" : "个人 API 密钥", text: $key)
                        .focused($editing, equals: .key)
                        .keyboardType(.asciiCapable).privacySensitive()
                        .accessibilityIdentifier("cloud.key")
                } header: {
                    Text("服务地址、模型与 API 密钥")
                } footer: {
                    Text("密钥仅存入本机钥匙串。更换地址会移除已配对的旧密钥。修改配置会关闭授权，保存时不联网。")
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                if let credential = settings.credentialForDeletion {
                    Button(settings.hasKey ? "删除已保存的密钥" : "清除未配对的密钥", role: .destructive) {
                        deleting = credential
                    }
                    .accessibilityIdentifier("cloud.delete")
                    .confirmationDialog(settings.hasKey ? "删除密钥并关闭云端文字辅助？" : "清除钥匙串中未配对的密钥？",
                                        isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                        titleVisibility: .visible, presenting: deleting) { target in
                        Button("删除密钥", role: .destructive) { save(deleting: target) }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(didSave == nil ? "云端文字辅助" : "配置服务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(changed ? "取消" : "完成") { dismiss() }.accessibilityIdentifier("cloud.done")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存配置") { save() }
                        .disabled(!changed)
                        .accessibilityIdentifier("cloud.save")
                }
            }
            .alert("云端文字辅助", isPresented: .init(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var authorization: some View {
        Section {
            if settings.needsDisableRetry {
                Text("本次已停止发送，但关闭状态尚未保存。请重试保存，以免下次启动仍为开启。")
                    .foregroundStyle(.orange)
            }
            if settings.authorization != nil || settings.needsDisableRetry { disableButton }
            CloudDisclosure(root: settings.root, model: settings.model)
            if settings.authorization == nil && !settings.needsDisableRetry {
                Button("开启云端文字辅助") {
                    do { try settings.enable() }
                    catch { errorMessage = (error as? CloudError ?? .storage).message }
                }
                .disabled(!settings.hasKey || changed)
                .accessibilityIdentifier("cloud.enable")
                if !settings.localOnly { disableButton }
            }
        } header: {
            Text(settings.authorization != nil ? "已开启" : settings.localOnly ? "仅在本机使用" : "已关闭")
        } footer: {
            Text("先保存配置，再单独开启。开启时不发送或补发。关闭会停止等待中的请求，已发送的文字无法撤回。")
        }
    }

    private var disableButton: some View {
        let title = settings.authorization == nil ? "仅在本机使用" : "关闭云端文字辅助"
        return Button(settings.needsDisableRetry ? "重试保存关闭状态" : title) {
            do { try settings.disable() }
            catch { errorMessage = "本次已停止发送，请重试保存关闭状态。" }
        }
        .accessibilityIdentifier("cloud.disable")
    }

    private func save(deleting target: CloudService? = nil) {
        editing = nil
        do {
            if let target {
                guard target == settings.credentialForDeletion else {
                    errorMessage = "密钥已变更，请重新核对。"
                    return
                }
                try settings.deleteKey()
            } else {
                try settings.save(root: root, model: model, key: key.isEmpty ? nil : key)
            }
            key = ""
            root = settings.root
            model = settings.model
            if let didSave {
                didSave()
                dismiss()
            }
        } catch {
            errorMessage = (error as? CloudError ?? .storage).message
        }
    }
}

struct CloudConfirmationView: View {
    let session: ReaderSession
    @State private var configuring = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            if let prompt = session.cloudConfirmation {
                Form {
                    Section {
                        CloudDisclosure(root: prompt.root, model: prompt.model, selectionOnly: prompt.selectionOnly,
                                        chapterUnconfirmed: prompt.source.needsReview)
                        if prompt.action == .explain {
                            Button("配置服务", systemImage: "gearshape") { configuring = true }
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
                            Button("仅在本机使用") {
                                do { try session.useLocalOnly(prompt) }
                                catch {
                                    session.refreshCloudConfirmation(prompt)
                                    errorMessage = "本次已停止发送，请重试保存「仅在本机使用」。"
                                }
                            }
                            .accessibilityIdentifier("cloud.local")
                        }
                    }
                }
                .navigationTitle("云端文字辅助")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { session.cloudConfirmation = nil }.accessibilityIdentifier("cloud.cancel")
                    }
                }
                .sheet(isPresented: $configuring) {
                    CloudSettingsView(settings: session.cloudSettings) { session.refreshCloudConfirmation(prompt) }
                }
                .alert("请核对云端设置", isPresented: .init(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                    Button("知道了", role: .cancel) {}
                } message: { Text(errorMessage ?? "") }
            }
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
