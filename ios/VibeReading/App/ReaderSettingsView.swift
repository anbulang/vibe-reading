import SwiftUI

struct ReaderSettingsView: View {
    let settings: CloudSettings
    // 首次说明内的配置只负责保存，回到说明后再由读者选择。
    let didSave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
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
        Form {
            modelSection
            if didSave == nil { accessSection }
            if let credential = settings.credentialForDeletion {
                deleteSection(credential)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    if changed {
                        Text("取消")
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").fontWeight(.semibold)
                            Text("返回")
                        }
                    }
                }
                .accessibilityIdentifier("cloud.done")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .disabled(!changed)
                    .accessibilityIdentifier("cloud.save")
            }
        }
        .alert("请检查设置", isPresented: .init(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private var modelSection: some View {
        Section {
            LabeledContent {
                statusLabel
            } label: {
                Label("AI 解释与追问", systemImage: "sparkles")
            }
            settingRow("服务地址", icon: "network") {
                TextField("HTTPS 服务根地址", text: $root)
                    .focused($editing, equals: .root)
                    .keyboardType(.URL)
                    .submitLabel(.next)
                    .onSubmit { editing = .model }
                    .accessibilityIdentifier("cloud.root")
            }
            settingRow("模型名称", icon: "cpu") {
                TextField("输入模型名称", text: $model)
                    .focused($editing, equals: .model)
                    .submitLabel(.next)
                    .onSubmit { editing = .key }
                    .accessibilityIdentifier("cloud.model")
            }
            settingRow("API 密钥", icon: "key") {
                SecureField(settings.hasKey ? "已保存，输入新密钥可更换" : "输入个人 API 密钥", text: $key)
                    .focused($editing, equals: .key)
                    .keyboardType(.asciiCapable)
                    .privacySensitive()
                    .accessibilityIdentifier("cloud.key")
            }
        } header: {
            Text("AI 与模型").textCase(nil)
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                Text("密钥仅保存在本机钥匙串。更换服务地址会移除旧密钥。")
                Text("保存配置不会联网。修改后需重新开启 AI 解释与追问。")
                if didSave != nil {
                    Text("保存后返回「确认发送」，核对接收方后再决定是否发送。")
                }
                #if DEBUG
                if DebugFixture.current != nil {
                    Text("隔离样书，仅在内存中演练，不联网。请勿输入个人密钥。").foregroundStyle(.orange)
                }
                #endif
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }

    private var statusLabel: some View {
        let status = settings.status
        let value: String = switch status {
        case .missingKey: "未设置密钥"
        case .unpairedKey: "密钥未配对"
        case .ready: "待开启"
        case .enabled: "已开启"
        case .localOnly: "仅在本机使用"
        case .disablePending: "关闭待保存"
        }
        return Text(value)
            .foregroundStyle(status == .enabled ? Color.green :
                             (status == .disablePending || status == .unpairedKey ? .orange : .secondary))
            .accessibilityIdentifier("cloud.status")
    }

    private func settingRow(_ title: String, icon: String, @ViewBuilder input: () -> some View) -> some View {
        let stacked = sizeClass == .compact || typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Label(title, systemImage: icon)
                .fixedSize(horizontal: !stacked, vertical: true)
            input()
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .accessibilityLabel(title)
        }
        .padding(.vertical, stacked ? 5 : 0)
    }

    private var accessSection: some View {
        Section {
            if settings.needsDisableRetry {
                Text("本次已停止发送，但关闭状态尚未保存。请重试保存，以免下次启动仍为开启。")
                    .foregroundStyle(.orange)
            }
            if settings.authorization != nil || settings.needsDisableRetry { disableButton }
            CloudDisclosure(root: settings.root, model: settings.model, showFixtureNotice: false)
            if settings.authorization == nil && !settings.needsDisableRetry {
                Button("开启 AI 解释与追问") {
                    do { try settings.enable() }
                    catch { errorMessage = (error as? CloudError ?? .storage).message }
                }
                .disabled(!settings.hasKey || changed)
                .accessibilityIdentifier("cloud.enable")
                if !settings.localOnly { disableButton }
            }
        } header: {
            Text("联网权限")
        } footer: {
            Text("开启时不会发送或补发内容。关闭会停止等待中的请求，已发送的文字无法撤回。")
        }
    }

    private var disableButton: some View {
        let title = settings.authorization == nil ? "仅在本机使用" : "关闭 AI 解释与追问"
        return Button(settings.needsDisableRetry ? "重试保存关闭状态" : title) {
            do { try settings.disable() }
            catch { errorMessage = "本次已停止发送，请重试保存关闭状态。" }
        }
        .accessibilityIdentifier("cloud.disable")
    }

    private func deleteSection(_ credential: CloudService) -> some View {
        Section {
            Button(settings.hasKey ? "删除已保存的密钥" : "清除未配对的密钥", role: .destructive) {
                deleting = credential
            }
            .accessibilityIdentifier("cloud.delete")
            .confirmationDialog(settings.hasKey ? "删除密钥并关闭 AI 解释与追问？" : "清除钥匙串中未配对的密钥？",
                                isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { target in
                Button("删除密钥", role: .destructive) { save(deleting: target) }
            }
        }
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
