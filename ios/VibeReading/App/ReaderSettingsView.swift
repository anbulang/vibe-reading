import SwiftUI

struct ReaderSettingsView: View {
    let settings: CloudSettings
    // 首次说明内的配置只负责保存，回到说明后再由读者选择。
    let didSave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var narrowForm = false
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
            if didSave == nil {
                accessSection
                organizationAccess
                supplementPreference
            }
            if let credential = settings.credentialForDeletion {
                deleteSection(credential)
            }
        }
        // iPad 的 540 点表单也可能标为 compact。用窗口实际宽度决定是否换行，
        // 让横屏输入模型名称时，下一行密钥仍留在键盘上方。
        .onGeometryChange(for: Bool.self) { $0.size.width < 420 } action: { narrowForm = $0 }
        .interactiveDismissDisabled(changed)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(changed ? "取消" : "完成") { dismiss() }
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
                Text(settings.keyStorageHint)
                Text("保存配置不会联网。修改后需分别重新开启原卡对话和章末整理的联网权限。")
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
        case .localOnly: "原卡仅在本机使用"
        case .disablePending: "关闭待保存"
        }
        return Text(value)
            .foregroundStyle(status == .enabled ? Color.green :
                             (status == .disablePending || status == .unpairedKey ? .orange : .secondary))
            .accessibilityIdentifier("cloud.status")
    }

    private func settingRow(_ title: String, icon: String, @ViewBuilder input: () -> some View) -> some View {
        let stacked = narrowForm || typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            // Form 中的 Label 会把标题压成仅图标的窄列，横屏键盘弹出后密钥行被挤到屏外。
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
            }
            .fixedSize(horizontal: !stacked, vertical: true)
            input()
                .textFieldStyle(.plain)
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
            Text("联网权限 · 原卡解释与追问")
        } footer: {
            Text("开启时不会发送或补发内容。关闭会停止等待中的请求，已发送的文字无法撤回。")
        }
    }

    private var organizationAccess: some View {
        Section {
            let pending = settings.needsOrganizationDisableRetry
            let enabled = settings.organizationAuthorization != nil
            if pending {
                Text("本次已停止发送，但关闭状态尚未保存。请重试，以免下次启动仍为开启。")
                    .foregroundStyle(.orange)
            }
            if pending || enabled {
                Button(pending ? "重试保存章末关闭状态" : "关闭章末 AI 整理") {
                    do { try settings.disableOrganization() }
                    catch { errorMessage = "本次已停止发送，请重试保存章末关闭状态。" }
                }
                .accessibilityIdentifier("organization.disable")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("接收方  \(settings.root) · \(settings.model)").font(.headline)
                    .accessibilityIdentifier("organization.receiver")
                Text("开启后，所有书到达章末时自动发送本章必要文字。同一版材料只自动发送一次。手动重试或重新整理会再次发送。")
                Text("**发送内容**　书名、可用作者、章名、小节及部分原文，本章标记、备注、已发送的问题与相关解答、已收录手写的识别文字。材料过长时只发送一部分。")
                    .accessibilityIdentifier("organization.scope")
                Text("**留在 iPad**　PDF 文件、原墨迹、附件、未收录手写和识别结果、未发草稿、示例回答及录制内容。")
                Text("与原卡对话分别授权。书名可能来自文件名或改名，作者取自 PDF。服务可能按用量计费。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            if !pending && !enabled {
                Button("允许章末自动发送并整理") {
                    do { try settings.enableOrganization() }
                    catch { errorMessage = (error as? CloudError ?? .storage).message }
                }
                .disabled(!settings.hasKey || changed)
                .accessibilityIdentifier("organization.enable")
            }
        } header: {
            Text("联网权限 · 章末 AI 整理")
        } footer: {
            Text("开启时不发送，不补发之前的章节。关闭会停止等待中的请求，已发出的文字无法撤回。")
        }
    }

    private var supplementPreference: some View {
        Section {
            Toggle("建议补充未标记的重点", isOn: Binding(get: { settings.supplementsEnabled }, set: { enabled in
                do { try settings.setSupplementsEnabled(enabled) }
                catch { errorMessage = "补充偏好未保存，请重试。" }
            }))
            .accessibilityIdentifier("organization.supplements")
        } header: {
            Text("AI 补充")
        } footer: {
            Text("独立于联网权限。关闭后隐藏待采纳建议，已采纳的卡片保留。更改开关不会发送材料。")
        }
    }

    private var disableButton: some View {
        let title = settings.authorization == nil ? "原卡仅在本机使用" : "关闭 AI 解释与追问"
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
            .confirmationDialog(settings.hasKey ? "删除密钥并关闭两项联网权限？" : "清除钥匙串中未配对的密钥？",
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
