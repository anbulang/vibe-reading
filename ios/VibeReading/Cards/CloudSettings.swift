import Foundation
import Observation
import Security

/// 可随原卡保存的身份。模型可以变更，凭据标识与密钥内容无关。
struct CloudService: Codable, Equatable, Sendable {
    let root: String
    let credentialID: UUID
}

/// 只在本次开启期间有效，禁止存档。关闭再开也不能续发上一次排队的问题。
struct CloudAuthorization: Equatable, Sendable {
    let service: CloudService
    let model: String
    private let activationID = UUID()
}

typealias CloudTransport = @MainActor @Sendable (URLRequest) async throws -> (Data, Int)

@MainActor
protocol CloudStorage: AnyObject {
    var preferences: Data? { get set }
    func readCredential() throws -> Data?
    func writeCredential(_ data: Data?) throws
}

private final class VolatileCloudStorage: CloudStorage {
    var preferences: Data?
    private var credential: Data?
    func readCredential() throws -> Data? { credential }
    func writeCredential(_ data: Data?) throws { credential = data }
}

private final class DeviceCloudStorage: CloudStorage {
    private let name = "vr.cloud.settings"
    var preferences: Data? {
        get { UserDefaults.standard.data(forKey: name) }
        set { UserDefaults.standard.set(newValue, forKey: name) }
    }

    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "VibeReading") + ".cloud",
         kSecAttrAccount as String: "chat"]
    }

    func readCredential() throws -> Data? {
        var query = item
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw CloudError.storage }
        return data
    }

    func writeCredential(_ data: Data?) throws {
        guard let data else {
            let status = SecItemDelete(item as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw CloudError.storage }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(attributes) { _, value in value } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CloudError.storage }
    }
}

@MainActor @Observable
final class CloudSettings {
    private struct Preferences: Codable, Equatable {
        var root = CloudChat.defaultRoot
        var model = CloudChat.defaultModel
        var credentialID: UUID?
        var enabled = false
        var localOnly = false
        // #11 存档无章末授权，AI 补充偏好默认开启。
        var organizationID: UUID?
        var supplements: Bool?

        var service: CloudService? { credentialID.map { CloudService(root: root, credentialID: $0) } }
    }

    /// 钥匙串与偏好分别落盘。任何一边写入中断时，都不能向不同的根地址发送原密钥。
    private struct Credential: Codable {
        let service: CloudService
        let key: String
        var revokedOrganizationID: UUID?
    }

    private let storage: any CloudStorage
    private let transport: CloudTransport
    private var preferences = Preferences()
    // 与最后一次读写成功的原值比较。一次撤权写入失败不影响另一项仍有效的授权。
    private var savedPreferences: Data?
    // 保存中断后只记住可确认清除的身份，不能据此授权或恢复历史。
    private var unpairedCredential: CloudService?
    private(set) var authorization: CloudAuthorization?
    private(set) var needsDisableRetry = false
    private(set) var organizationAuthorization: CloudAuthorization?
    private var pendingOrganizationRevocation: UUID?
    var needsOrganizationDisableRetry: Bool { pendingOrganizationRevocation != nil }
    @ObservationIgnored var onOrganizationRevoke: (() -> Void)?
    @ObservationIgnored var onSupplementsChange: (() -> Void)?
    var supplementsEnabled: Bool { preferences.supplements ?? true }
    @ObservationIgnored private var pending: [UUID: (organization: Bool, cancel: () -> Void)] = [:]
    @ObservationIgnored var onRevoke: (() -> Void)?

    var root: String { preferences.root }
    var model: String { preferences.model }
    var hasKey: Bool { preferences.credentialID != nil }
    var localOnly: Bool { preferences.localOnly }
    var service: CloudService? { preferences.service }
    var credentialForDeletion: CloudService? { service ?? unpairedCredential }

    var keyStorageHint: String {
        if unpairedCredential != nil {
            return "本机钥匙串中有未配对的密钥。仅修改服务地址不会删除它。如需删除，请点下方「清除未配对的密钥」。"
        }
        return "密钥仅保存在本机钥匙串。更换服务地址会移除已配对的旧密钥。"
    }

    enum Status { case missingKey, unpairedKey, ready, enabled, localOnly, disablePending }

    /// 展示已保存的设置。密钥存在、字段正在编辑都不能代替发送授权。
    var status: Status {
        if needsDisableRetry { return .disablePending }
        if authorization != nil { return .enabled }
        if unpairedCredential != nil { return .unpairedKey }
        if localOnly { return .localOnly }
        return hasKey ? .ready : .missingKey
    }

    /// 正常应用显式选用设备存储与真实传输。默认初始化只使用进程内配置，不能联网。
    static func live() -> CloudSettings {
        CloudSettings(storage: DeviceCloudStorage()) { try await CloudChat.transfer($0) }
    }

    init(storage: any CloudStorage = VolatileCloudStorage(),
         transport: @escaping CloudTransport = { _ in throw CloudError.offline }) {
        self.storage = storage
        self.transport = transport
        // 偏好丢失或损坏时也要找出残留密钥。默认配置没有配对身份，不能据此恢复授权。
        savedPreferences = storage.preferences
        preferences = storedPreferences() ?? Preferences()
        let stored = try? storedCredential()
        guard let service, stored?.service == service else {
            unpairedCredential = stored?.service
            preferences.credentialID = nil
            preferences.enabled = false
            preferences.organizationID = nil
            return
        }
        if let id = preferences.organizationID, id != stored?.revokedOrganizationID {
            organizationAuthorization = CloudAuthorization(service: service, model: preferences.model)
        }
        if preferences.enabled && !preferences.localOnly {
            authorization = CloudAuthorization(service: service, model: preferences.model)
        }
    }

    private func storedPreferences() -> Preferences? {
        guard let data = storage.preferences, let saved = try? JSONDecoder().decode(Preferences.self, from: data),
              (try? CloudChat.normalizedRoot(saved.root)) == saved.root, !saved.model.libraryNameKey.isEmpty
        else { return nil }
        return saved
    }

    func save(root: String, model: String, key: String? = nil) throws {
        let root = try CloudChat.normalizedRoot(root)
        let model = model.libraryNameKey
        guard !model.isEmpty else { throw CloudError.invalidModel }
        let newKey = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let newKey, !CloudChat.validKey(newKey) { throw CloudError.invalidKey }
        let changedAddress = root != self.root
        guard changedAddress || model != self.model || newKey != nil else { return }
        try revoke(chat: true, organization: true)
        var updated = preferences
        updated.root = root
        updated.model = model
        if let newKey {
            let identity = CloudService(root: root, credentialID: UUID())
            let credential = Credential(service: identity, key: newKey)
            try storage.writeCredential(JSONEncoder().encode(credential))
            unpairedCredential = nil
            updated.credentialID = identity.credentialID
        } else if changedAddress && hasKey {
            try storage.writeCredential(nil)
            updated.credentialID = nil
        }
        do {
            try persist(updated)
        } catch {
            // 钥匙串已变更，旧身份立即失效。只换模型时原配对仍有效。
            if changedAddress || newKey != nil { preferences.credentialID = nil }
            if newKey != nil, let id = updated.credentialID {
                unpairedCredential = CloudService(root: root, credentialID: id)
                try deleteKey()
            }
            throw error
        }
    }

    func deleteKey() throws {
        if let unpairedCredential {
            // 确认后再核对两处存储。新配置可能已经替换或重新配对，不能撤销它的授权。
            guard try storedCredential().service == unpairedCredential,
                  storedPreferences()?.service != unpairedCredential
            else { throw CloudError.storage }
            try storage.writeCredential(nil)
            self.unpairedCredential = nil
            return
        }
        guard hasKey else { throw CloudError.invalidKey }
        try revoke(chat: true, organization: true)
        try storage.writeCredential(nil)
        preferences.credentialID = nil
        try persist(preferences)
    }

    @discardableResult
    func enable() throws -> CloudAuthorization {
        guard let service else { throw CloudError.invalidKey }
        _ = try key(for: service)
        if let authorization { return authorization }
        var updated = preferences
        updated.enabled = true
        updated.localOnly = false
        try persist(updated)
        let grant = CloudAuthorization(service: service, model: model)
        authorization = grant
        return grant
    }

    @discardableResult
    func enableOrganization() throws -> CloudAuthorization {
        guard let service else { throw CloudError.invalidKey }
        _ = try key(for: service)
        if let organizationAuthorization { return organizationAuthorization }
        var updated = preferences
        updated.organizationID = UUID()
        try persist(updated)
        let grant = CloudAuthorization(service: service, model: model)
        organizationAuthorization = grant
        return grant
    }

    func setSupplementsEnabled(_ enabled: Bool) throws {
        guard enabled != supplementsEnabled else { return }
        var updated = preferences
        updated.supplements = enabled
        try persist(updated)
        for task in pending.values where task.organization { task.cancel() }
        onSupplementsChange?()
    }

    /// 即使本机写入失败也立即停止收发。调用方应提示读者重试保存关闭状态。
    func disable() throws {
        preferences.localOnly = true
        try revoke(chat: true, organization: false)
    }

    func disableOrganization() throws { try revoke(chat: false, organization: true) }

    private func stopChat() {
        let active = authorization != nil
        authorization = nil
        preferences.enabled = false
        for task in pending.values where !task.organization { task.cancel() }
        if active { onRevoke?() }
    }

    /// 仅撤权允许合并其他会话的新偏好。重新授权会换 ID，旧页面不能撤销新权限。
    private func mergeOrganizationRevocation(_ id: UUID?) throws {
        let data = storage.preferences
        guard data != savedPreferences else { return }
        guard var latest = storedPreferences(), data == storage.preferences else { throw CloudError.storage }
        guard latest.service == service, latest.model == model,
              latest.organizationID == id || latest.organizationID == nil else { throw CloudError.disabled }
        latest.organizationID = nil
        if needsDisableRetry {
            latest.enabled = false
            latest.localOnly = localOnly
        }
        preferences = latest
        savedPreferences = data
        if !latest.enabled || latest.localOnly { stopChat() }
    }

    private func revoke(chat: Bool, organization: Bool) throws {
        let wasEnabled = authorization != nil
        let organizationID = preferences.organizationID ?? pendingOrganizationRevocation
        if chat { stopChat() }
        if organization {
            let active = organizationAuthorization != nil
            organizationAuthorization = nil
            preferences.organizationID = nil
            for task in pending.values where task.organization { task.cancel() }
            if active { onOrganizationRevoke?() }
        }
        do {
            if organization && !chat { try mergeOrganizationRevocation(organizationID) }
            try persist(preferences)
        } catch CloudError.disabled {
            pendingOrganizationRevocation = nil
            throw CloudError.disabled
        } catch {
            if chat && (wasEnabled || localOnly) { needsDisableRetry = true }
            if organization, let organizationID {
                pendingOrganizationRevocation = organizationID
                // 偏好写不进去时，给同一把密钥记下本次撤销，防止重启后自动恢复旧授权。
                if storage.preferences == savedPreferences,
                   var credential = try? storedCredential(), credential.service == service {
                    credential.revokedOrganizationID = organizationID
                    try storage.writeCredential(JSONEncoder().encode(credential))
                }
            }
            throw error
        }
    }

    private func persist(_ updated: Preferences) throws {
        // 旧设置页不得在修改补充偏好时顺带恢复已被其他会话撤销的权限。
        guard storage.preferences == savedPreferences else { throw CloudError.storage }
        let data = try JSONEncoder().encode(updated)
        storage.preferences = data
        guard storage.preferences == data else { throw CloudError.storage }
        savedPreferences = data
        preferences = updated
        needsDisableRetry = false
        pendingOrganizationRevocation = nil
    }

    private func storedCredential() throws -> Credential {
        guard let data = try storage.readCredential(),
              let credential = try? JSONDecoder().decode(Credential.self, from: data),
              CloudChat.validKey(credential.key)
        else { throw CloudError.invalidKey }
        return credential
    }

    private func key(for service: CloudService) throws -> String {
        let credential = try storedCredential()
        guard credential.service == service else { throw CloudError.invalidKey }
        return credential.key
    }

    /// 捕获授权后可在后台检索。回到主线程真正发出请求时重新核对授权、服务和钥匙串。
    func send(context: ChapterContext, question: String?, history: [CloudTurn],
              authorization grant: CloudAuthorization,
              beforeSend: @escaping @MainActor @Sendable () async -> Bool = { true }) async throws -> CloudAnswer {
        let input = CloudChat.Input(root: grant.service.root, model: grant.model, context: context,
                                    question: question, history: history)
        return try await perform(grant, organization: false, beforeSend: beforeSend) {
            try CloudChat.request(for: input, key: $0)
        } decode: {
            try CloudChat.answer(data: $0, status: $1, context: context)
        }
    }

    func sendOrganization(_ evidence: OrganizationEvidence, authorization grant: CloudAuthorization,
                          beforeSend: @escaping @MainActor @Sendable () async -> Bool) async throws -> OrganizationCloud.Result {
        guard evidence.service == grant.service, evidence.supplements == supplementsEnabled else { throw CloudError.disabled }
        return try await perform(grant, organization: true, beforeSend: beforeSend) {
            try OrganizationCloud.request(evidence, model: grant.model, key: $0)
        } decode: {
            try OrganizationCloud.answer(data: $0, status: $1, evidence: evidence)
        }
    }

    private func perform<Output: Sendable>(_ grant: CloudAuthorization, organization: Bool,
                                           beforeSend: @escaping @MainActor @Sendable () async -> Bool,
                                           build: @escaping (String) throws -> URLRequest,
                                           decode: @escaping (Data, Int) throws -> Output) async throws -> Output {
        try Task.checkCancellation()
        guard (organization ? organizationAuthorization : authorization) == grant else { throw CloudError.disabled }
        let id = UUID()
        let task = Task {
            try Task.checkCancellation()
            guard await beforeSend() else { throw CloudError.invalidInput }
            try Task.checkCancellation()
            let request = try build(currentKey(grant, organization: organization))
            try Task.checkCancellation()
            let (body, status) = try await transport(request)
            try Task.checkCancellation()
            return try decode(body, status)
        }
        pending[id] = (organization, task.cancel)
        defer { pending[id] = nil }
        do {
            let answer = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            guard !task.isCancelled else { throw CancellationError() }
            _ = try currentKey(grant, organization: organization)
            return answer
        } catch where Task.isCancelled || task.isCancelled || error is CancellationError {
            throw CancellationError()
        } catch let error as CloudError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw CloudError.timeout
            default: throw CloudError.offline
            }
        } catch {
            throw CloudError.service
        }
    }

    private func currentKey(_ grant: CloudAuthorization, organization: Bool) throws -> String {
        guard (organization ? organizationAuthorization : authorization) == grant,
              storage.preferences == savedPreferences
        else { throw CloudError.disabled }
        let credential = try storedCredential()
        guard credential.service == grant.service else { throw CloudError.invalidKey }
        if organization, credential.revokedOrganizationID == preferences.organizationID { throw CloudError.disabled }
        return credential.key
    }
}
