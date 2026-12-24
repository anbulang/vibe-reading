import XCTest
@testable import VibeReading

@MainActor
final class CloudSettingsTests: CloudPDFTestCase {
    private let storage = IsolatedStorage()
    private let root = "https://books.invalid/v2"

    func testSettingsDistinguishSavedCredentialsFromPermissionToSend() throws {
        let settings = CloudSettings(storage: storage) { _ in XCTFail("浏览设置时不应联网"); throw CloudError.offline }
        XCTAssertEqual(settings.status, .missingKey)
        try settings.save(root: root, model: "one", key: "synthetic-A")
        XCTAssertEqual(settings.status, .ready)
        XCTAssertNil(settings.authorization)
        try settings.enable()
        XCTAssertEqual(settings.status, .enabled)
        XCTAssertEqual(CloudSettings(storage: storage).status, .enabled)
        try settings.save(root: root, model: "two")
        XCTAssertEqual(settings.status, .ready)
        try settings.enable()
        try settings.deleteKey()
        XCTAssertEqual(settings.status, .missingKey)
        try settings.disable()
        XCTAssertEqual(settings.status, .localOnly)
        try settings.save(root: root, model: "two", key: "synthetic-B")
        XCTAssertEqual(CloudSettings(storage: storage).status, .localOnly)
    }

    func testSavingAndEnablingNeverSendAndOnlyLocalIsADistinctChoice() throws {
        let settings = CloudSettings(storage: storage) { _ in XCTFail("意外请求"); throw CloudError.offline }
        XCTAssertEqual(settings.root, "https://api.deepseek.com")
        XCTAssertEqual(settings.model, "deepseek-flash")
        XCTAssertNil(settings.authorization)
        XCTAssertFalse(settings.localOnly)
        XCTAssertFalse(settings.hasKey)
        XCTAssertNil(settings.credentialForDeletion)
        XCTAssertThrowsError(try settings.enable())
        try settings.disable()
        XCTAssertTrue(CloudSettings(storage: storage).localOnly)
        try settings.save(root: " HTTPS://BOOKS.invalid:443/v2/ ", model: " reader ", key: "synthetic-A")
        XCTAssertEqual(settings.root, root)
        XCTAssertEqual(settings.model, "reader")
        XCTAssertTrue(settings.hasKey)
        XCTAssertNil(settings.authorization)
        XCTAssertNil(CloudSettings(storage: storage).authorization)
        let prefs = try XCTUnwrap(storage.preferences)
        XCTAssertFalse(String(decoding: prefs, as: UTF8.self).contains("synthetic-A"))
        let grant = try settings.enable()
        XCTAssertFalse(settings.localOnly)
        XCTAssertEqual(settings.authorization, grant)
        let restored = CloudSettings(storage: storage)
        XCTAssertEqual(restored.authorization?.service, grant.service)
        XCTAssertEqual(restored.authorization?.model, "reader")
        XCTAssertNotEqual(restored.authorization, grant)
    }

    func testModelChangeKeepsIdentityButCredentialOrAddressChangeDoesNot() throws {
        let settings = CloudSettings(storage: storage)
        try settings.save(root: root, model: "one", key: "synthetic-A")
        let first = try settings.enable()
        XCTAssertEqual(settings.credentialForDeletion, first.service)
        var revoked = 0
        settings.onRevoke = { revoked += 1 }
        try settings.save(root: root + "/", model: "two")
        XCTAssertEqual(revoked, 1)
        XCTAssertNil(settings.authorization)
        XCTAssertEqual(settings.service, first.service)
        XCTAssertEqual(try settings.enable().service, first.service)
        try settings.save(root: root, model: "two", key: "synthetic-B")
        XCTAssertNil(settings.authorization)
        let second = try settings.enable()
        XCTAssertEqual(second.service.root, first.service.root)
        XCTAssertNotEqual(second.service.credentialID, first.service.credentialID)
        try settings.save(root: root + "/other", model: "two")
        XCTAssertEqual(revoked, 3)
        XCTAssertNil(settings.authorization)
        XCTAssertNil(settings.service)
        XCTAssertFalse(settings.hasKey)
        XCTAssertThrowsError(try settings.enable())
        XCTAssertNil(storage.secret)
        XCTAssertThrowsError(try CloudSettings(storage: storage).enable())
        try settings.save(root: root, model: "one", key: "synthetic-C")
        _ = try settings.enable()
        try settings.deleteKey()
        XCTAssertNil(settings.authorization)
        XCTAssertNil(storage.secret)
        XCTAssertFalse(CloudSettings(storage: storage).hasKey)
    }

    func testInvalidEditsDoNotOverwriteAnExistingConfiguration() throws {
        let settings = CloudSettings(storage: storage)
        try settings.save(root: root, model: "valid", key: "synthetic-A")
        let original = try settings.enable()
        for invalid in ["http://x.invalid", "https://y@x.invalid", "https://x.invalid?key", "https://x.invalid#fragment"] {
            XCTAssertThrowsError(try settings.save(root: invalid, model: "m"))
        }
        XCTAssertThrowsError(try settings.save(root: root, model: " \u{200b}"))
        XCTAssertThrowsError(try settings.save(root: root, model: "m", key: "x\ny"))
        XCTAssertEqual(settings.authorization, original)
        XCTAssertEqual(settings.root, root)
    }

    func testInterruptedCredentialChangeInvalidatesOldServiceUntilSavedAndEnabledAgain() async throws {
        let context = try sample()
        let other = "https://other.invalid"
        for (address, key) in [(root, "synthetic-B"), (other, nil), (other, "synthetic-C")] {
            let storage = IsolatedStorage()
            var requests: [URLRequest] = []
            let settings = CloudSettings(storage: storage) { request in
                requests.append(request)
                return (Self.reply, 200)
            }
            try settings.save(root: root, model: "reader", key: "synthetic-A")
            let original = try settings.enable()
            storage.preferenceWritesRemaining = 1 // 允许撤销授权落盘，拒绝后续配置。
            XCTAssertThrowsError(try settings.save(root: address, model: "reader", key: key)) {
                XCTAssertEqual($0 as? CloudError, .storage)
            }
            storage.preferenceWritesRemaining = nil
            XCTAssertNil(storage.secret, "保存失败不能留下无法从设置中删除的密钥")
            for current in [settings, CloudSettings(storage: storage)] {
                XCTAssertNil(current.authorization)
                XCTAssertFalse(current.needsDisableRetry)
                XCTAssertFalse(current.hasKey)
                XCTAssertNil(current.credentialForDeletion)
                XCTAssertNil(current.service)
                XCTAssertThrowsError(try current.enable()) {
                    XCTAssertEqual($0 as? CloudError, .invalidKey)
                }
                await expectFailure(.disabled, from: current, context: context, grant: original)
            }

            try settings.save(root: address, model: "retry", key: "synthetic-R")
            XCTAssertNil(settings.authorization)
            XCTAssertNil(CloudSettings(storage: storage).authorization)
            await expectFailure(.disabled, from: settings, context: context, grant: original)
            let recovered = try settings.enable()
            XCTAssertNotEqual(recovered.service.credentialID, original.service.credentialID)
            XCTAssertTrue(requests.isEmpty)
            _ = try await settings.send(context: context, question: nil, history: [], authorization: recovered)
            XCTAssertEqual(requests.count, 1)
            XCTAssertEqual(requests.first?.url?.absoluteString, address + "/chat/completions")
            XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic-R")
        }
    }

    func testInterruptedModelChangeKeepsThePairedCredentialAndLocalChoice() throws {
        let settings = CloudSettings(storage: storage)
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        let original = try settings.enable()
        try settings.disable()
        storage.preferenceWritesRemaining = 1
        XCTAssertThrowsError(try settings.save(root: root, model: "other")) {
            XCTAssertEqual($0 as? CloudError, .storage)
        }
        storage.preferenceWritesRemaining = nil
        for current in [settings, CloudSettings(storage: storage)] {
            XCTAssertTrue(current.localOnly)
            XCTAssertNil(current.authorization)
            XCTAssertFalse(current.needsDisableRetry)
            XCTAssertTrue(current.hasKey)
            XCTAssertEqual(current.service, original.service)
            XCTAssertEqual(current.model, "reader")
        }
        XCTAssertEqual(try settings.enable().service, original.service)
    }

    func testFailedCleanupDoesNotAdoptAnUnpairedCredentialAfterRestart() throws {
        let settings = CloudSettings(storage: storage)
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        let original = try settings.enable()
        storage.preferenceWritesRemaining = 1
        storage.failDelete = true
        XCTAssertThrowsError(try settings.save(root: root, model: "reader", key: "synthetic-B")) {
            XCTAssertEqual($0 as? CloudError, .storage)
        }
        storage.preferenceWritesRemaining = nil
        storage.failDelete = false
        XCTAssertNotNil(storage.secret)
        let restored = CloudSettings(storage: storage)
        for current in [settings, restored] {
            XCTAssertNil(current.authorization)
            XCTAssertNil(current.service)
            XCTAssertFalse(current.hasKey)
            XCTAssertNotNil(current.credentialForDeletion)
            XCTAssertEqual(current.status, .unpairedKey)
            XCTAssertNotEqual(current.credentialForDeletion, original.service)
            XCTAssertThrowsError(try current.enable())
        }
        try restored.save(root: root, model: "reader", key: "synthetic-R")
        XCTAssertNil(restored.authorization)
        let replacement = try restored.enable()
        XCTAssertNotEqual(replacement.service, original.service)
        XCTAssertEqual(restored.credentialForDeletion, replacement.service)
        try restored.deleteKey()
        XCTAssertNil(restored.credentialForDeletion)
    }

    private func leaveUnpairedKey(in storage: IsolatedStorage, replacing: Bool = true) throws -> CloudSettings {
        let settings = CloudSettings(storage: storage)
        if replacing {
            try settings.save(root: root, model: "reader", key: "synthetic-A")
            try settings.enable()
        }
        storage.preferenceWritesRemaining = 1
        storage.failDelete = true
        XCTAssertThrowsError(try settings.save(root: root, model: "reader", key: "synthetic-B")) {
            XCTAssertEqual($0 as? CloudError, .storage)
        }
        XCTAssertNotNil(storage.secret)
        return settings
    }

    func testKeyStorageHintTracksWhatChangingTheServiceAddressActuallyRemoves() throws {
        let settings = try leaveUnpairedKey(in: storage)
        storage.preferenceWritesRemaining = nil
        storage.failDelete = false
        let secret = try XCTUnwrap(storage.secret)
        XCTAssertTrue(settings.keyStorageHint.contains("清除未配对的密钥"))
        try settings.save(root: root + "/other", model: "reader")
        let restored = CloudSettings(storage: storage)
        XCTAssertEqual(storage.secret, secret)
        XCTAssertTrue(restored.keyStorageHint.contains("仅修改服务地址不会删除"))
        XCTAssertFalse(restored.hasKey)
        try restored.deleteKey()
        XCTAssertNil(storage.secret)
        XCTAssertFalse(restored.keyStorageHint.contains("未配对"))
        try restored.save(root: root, model: "reader", key: "synthetic-C")
        XCTAssertTrue(restored.keyStorageHint.contains("已配对"))
        try restored.save(root: root + "/other", model: "reader")
        XCTAssertNil(storage.secret)
    }

    func testUnpairedKeyCanBeClearedExplicitlyEvenWhilePreferencesRemainUnwritable() throws {
        for replacing in [false, true] {
            for restart in [false, true] {
                let storage = IsolatedStorage()
                let first = try leaveUnpairedKey(in: storage, replacing: replacing)
                let settings = restart ? CloudSettings(storage: storage) : first
                let saved = storage.preferences
                XCTAssertFalse(settings.hasKey)
                XCTAssertNil(settings.service)
                let target = try XCTUnwrap(settings.credentialForDeletion)
                XCTAssertThrowsError(try settings.enable())
                XCTAssertThrowsError(try settings.deleteKey())
                XCTAssertNotNil(storage.secret)
                XCTAssertEqual(settings.credentialForDeletion, target)
                storage.failDelete = false
                XCTAssertNoThrow(try settings.deleteKey())
                XCTAssertNil(storage.secret)
                XCTAssertEqual(storage.preferences, saved)
                XCTAssertNil(settings.authorization)
                XCTAssertNil(settings.credentialForDeletion)
                let restored = CloudSettings(storage: storage)
                XCTAssertFalse(restored.hasKey)
                XCTAssertNil(restored.credentialForDeletion)
            }
        }
    }

    func testMissingOrDamagedPreferencesExposeOnlyAnExplicitUnpairedKeyCleanup() throws {
        for damaged in [nil, Data("not-json".utf8)] {
            let storage = IsolatedStorage()
            let original = CloudSettings(storage: storage)
            try original.save(root: root, model: "reader", key: "synthetic-A")
            let grant = try original.enable()
            let secret = try XCTUnwrap(storage.secret)
            storage.preferences = damaged

            let restored = CloudSettings(storage: storage)
            XCTAssertEqual(restored.status, .unpairedKey)
            XCTAssertEqual(restored.credentialForDeletion, grant.service)
            XCTAssertFalse(restored.hasKey)
            XCTAssertNil(restored.authorization)
            XCTAssertThrowsError(try restored.enable())
            XCTAssertEqual(storage.secret, secret)
            storage.failDelete = true
            XCTAssertThrowsError(try restored.deleteKey())
            XCTAssertEqual(restored.credentialForDeletion, grant.service)
            storage.failDelete = false
            XCTAssertNoThrow(try restored.deleteKey())
            XCTAssertNil(storage.secret)
            XCTAssertEqual(storage.preferences, damaged)
            XCTAssertNil(restored.credentialForDeletion)
            XCTAssertEqual(CloudSettings(storage: storage).status, .missingKey)
        }
    }

    func testCleanupAfterPreferenceLossRejectsRestoredPairingAndReplacedKey() throws {
        let original = CloudSettings(storage: storage)
        try original.save(root: root, model: "reader", key: "synthetic-A")
        let grant = try original.enable()
        let prefs = try XCTUnwrap(storage.preferences)
        storage.preferences = nil
        let stale = CloudSettings(storage: storage)
        XCTAssertEqual(stale.credentialForDeletion, grant.service)

        storage.preferences = prefs
        XCTAssertThrowsError(try stale.deleteKey())
        XCTAssertEqual(CloudSettings(storage: storage).authorization?.service, grant.service)
        try original.save(root: root, model: "reader", key: "synthetic-B")
        let replacement = try XCTUnwrap(storage.secret)
        storage.preferences = nil
        XCTAssertThrowsError(try stale.deleteKey())
        XCTAssertEqual(storage.secret, replacement)
    }

    func testStaleUnpairedKeyCleanupDoesNotDeleteOrDisableAReplacement() throws {
        let stale = try leaveUnpairedKey(in: storage)
        let restored = CloudSettings(storage: storage)
        storage.preferenceWritesRemaining = nil
        storage.failDelete = false
        let current = CloudSettings(storage: storage)
        try current.save(root: root, model: "reader", key: "synthetic-C")
        let grant = try current.enable()
        let saved = storage.preferences
        let secret = storage.secret
        for old in [stale, restored] {
            XCTAssertThrowsError(try old.deleteKey())
            XCTAssertEqual(storage.secret, secret)
            XCTAssertEqual(storage.preferences, saved)
            XCTAssertEqual(CloudSettings(storage: storage).authorization?.service, grant.service)
        }
    }

    func testChangingAnAddressWithoutAPairedKeyDoesNotSilentlyDeleteAnUnknownCredential() throws {
        let settings = try leaveUnpairedKey(in: storage)
        storage.preferenceWritesRemaining = nil
        storage.failDelete = false
        let unpaired = storage.secret
        try settings.save(root: "https://other.invalid", model: "reader")
        XCTAssertEqual(storage.secret, unpaired)
        XCTAssertFalse(settings.hasKey)
        XCTAssertThrowsError(try settings.enable())
        try settings.deleteKey()
        XCTAssertNil(storage.secret)
    }

    func testCleanupRechecksThatStoredSettingsStillDoNotMatchTheCredential() throws {
        let current = CloudSettings(storage: storage)
        try current.save(root: root, model: "reader", key: "synthetic-A")
        let original = storage.preferences
        try current.save(root: root, model: "reader", key: "synthetic-B")
        let grant = try current.enable()
        let saved = storage.preferences
        storage.preferences = original
        let stale = CloudSettings(storage: storage)
        XCTAssertNil(stale.service)
        storage.preferences = saved
        XCTAssertThrowsError(try stale.deleteKey())
        XCTAssertEqual(CloudSettings(storage: storage).authorization?.service, grant.service)
    }

    func testCredentialsCannotCrossServicesEvenWhenStoresAreOutOfSync() async throws {
        let context = try sample()
        let settings = CloudSettings(storage: storage) { _ in XCTFail("意外使用旧密钥"); throw CloudError.offline }
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        let original = try settings.enable()
        let oldSecret = storage.secret
        let oldPreferences = storage.preferences
        storage.failWrite = true
        XCTAssertThrowsError(try settings.save(root: "https://other.invalid", model: "new"))
        XCTAssertNil(settings.authorization)
        XCTAssertEqual(settings.service, original.service)
        XCTAssertEqual(CloudSettings(storage: storage).service, original.service)
        XCTAssertNil(CloudSettings(storage: storage).authorization)
        await expectFailure(.disabled, from: settings, context: context, grant: original)
        storage.failWrite = false
        try settings.save(root: "https://other.invalid", model: "new", key: "synthetic-B")
        let replacement = try settings.enable()
        let newSecret = storage.secret
        storage.secret = oldSecret
        await expectFailure(.invalidKey, from: settings, context: context, grant: replacement)
        let stale = CloudSettings(storage: storage)
        XCTAssertNil(stale.authorization)
        XCTAssertThrowsError(try stale.enable())
        storage.preferences = oldPreferences
        storage.secret = newSecret
        XCTAssertNil(CloudSettings(storage: storage).authorization)
    }

    func testFailedDisableIsReportedButRevokesTheRunningProcessImmediately() async throws {
        let context = try sample()
        let settings = CloudSettings(storage: storage) { _ in XCTFail("关闭后不能发送"); throw CloudError.offline }
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        let grant = try settings.enable()
        var revoked = 0
        settings.onRevoke = { revoked += 1 }
        storage.preferenceWritesRemaining = 0
        XCTAssertThrowsError(try settings.disable()) {
            XCTAssertEqual($0 as? CloudError, .storage)
        }
        XCTAssertNil(settings.authorization)
        XCTAssertTrue(settings.localOnly)
        XCTAssertTrue(settings.needsDisableRetry, "重新打开设置仍须提供手动保存入口")
        XCTAssertEqual(settings.status, .disablePending)
        XCTAssertEqual(revoked, 1)
        await expectFailure(.disabled, from: settings, context: context, grant: grant)
        storage.preferenceWritesRemaining = nil
        try settings.disable()
        XCTAssertFalse(settings.needsDisableRetry)
        XCTAssertEqual(settings.status, .localOnly)
        XCTAssertNil(CloudSettings(storage: storage).authorization)
        XCTAssertEqual(revoked, 1)
    }

    func testDisabledReenabledAndPrecancelledRequestsNeverReachTransport() async throws {
        let context = try sample()
        let settings = CloudSettings(storage: storage) { _ in XCTFail("意外请求"); throw CloudError.offline }
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        let first = try settings.enable()
        try settings.disable()
        await expectFailure(.disabled, from: settings, context: context, grant: first)
        let current = try settings.enable()
        XCTAssertNotEqual(current, first)
        XCTAssertEqual(current.service, first.service)
        await expectFailure(.disabled, from: settings, context: context, grant: first)
        let task = Task { try await settings.send(context: context, question: nil, history: [], authorization: current) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("取消后不能发送")
        } catch is CancellationError {}
    }

    func testOnlyExplicitSendUsesTheCurrentKeyAndReturnsLocalSource() async throws {
        let context = try sample()
        var requests: [URLRequest] = []
        let settings = CloudSettings(storage: storage) { request in
            requests.append(request)
            return (Self.reply, 200)
        }
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        try settings.save(root: root, model: "reader", key: "synthetic-B")
        let grant = try settings.enable()
        XCTAssertTrue(requests.isEmpty)
        let answer = try await settings.send(context: context, question: "解释？", history: [], authorization: grant)
        XCTAssertEqual(answer, .explanation(text: "低于才启动。", sources: context.sources))
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.url?.absoluteString, "https://books.invalid/v2/chat/completions")
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic-B")
        try settings.disable()
        _ = try settings.enable()
        XCTAssertEqual(requests.count, 1)
    }

    func testTimeoutAndOfflineDoNotRetryOrFallBackToExamples() async throws {
        let context = try sample()
        for (code, expected) in [(URLError.timedOut, CloudError.timeout), (.notConnectedToInternet, .offline)] {
            var sent = 0
            let settings = CloudSettings { _ in
                sent += 1
                throw URLError(code)
            }
            try settings.save(root: root, model: "reader", key: "synthetic-A")
            let grant = try settings.enable()
            await expectFailure(expected, from: settings, context: context, grant: grant)
            XCTAssertEqual(sent, 1)
        }
    }

    func testRevocationCancelsInFlightTransportAndRejectsLateSuccess() async throws {
        let context = try sample()
        let started = expectation(description: "已开始受控传输")
        let finish = AsyncStream<Void>.makeStream()
        var cancelled = false
        let settings = CloudSettings { _ in
            started.fulfill()
            for await _ in finish.stream { break }
            cancelled = Task.isCancelled
            return (Self.reply, 200)
        }
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        let grant = try settings.enable()
        let task = Task { try await settings.send(context: context, question: nil, history: [], authorization: grant) }
        await fulfillment(of: [started], timeout: 3)
        try settings.disable()
        _ = try settings.enable()
        finish.continuation.finish()
        do {
            _ = try await task.value
            XCTFail("撤销后不能接收回答")
        } catch is CancellationError {}
        XCTAssertTrue(cancelled)
    }

    func testCallerCancellationOverridesLateTransportFailureWithoutRevokingOtherCards() async throws {
        let context = try sample()
        let started = expectation(description: "已开始受控传输")
        let finish = AsyncStream<Void>.makeStream()
        let settings = CloudSettings { _ in
            started.fulfill()
            for await _ in finish.stream { break }
            throw URLError(.timedOut)
        }
        try settings.save(root: root, model: "reader", key: "synthetic-A")
        let grant = try settings.enable()
        let task = Task { try await settings.send(context: context, question: nil, history: [], authorization: grant) }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        finish.continuation.finish()
        do {
            _ = try await task.value
            XCTFail("取消后的请求不能接收结果")
        } catch is CancellationError {}
        XCTAssertEqual(settings.authorization, grant)
    }

    private static let reply = Data(#"""
    {"choices":[{"finish_reason":"stop","message":{"role":"assistant",
    "content":"{\"type\":\"explanation\",\"text\":\"低于才启动。\",\"sources\":[1]}"}}]}
    """#.utf8)

    private func sample() throws -> ChapterContext {
        let book = try makeBook(lines: ["低于阈值才启动。"])
        return try ChapterContext(title: "示例", author: nil, chapter: nil, sources: [text("低于阈值才启动。", in: book)])
    }

    private func expectFailure(_ expected: CloudError, from settings: CloudSettings,
                               context: ChapterContext, grant: CloudAuthorization) async {
        do {
            _ = try await settings.send(context: context, question: nil, history: [], authorization: grant)
            XCTFail("无效授权或传输失败不应有回答")
        } catch { XCTAssertEqual(error as? CloudError, expected) }
    }
}

@MainActor
private final class IsolatedStorage: CloudStorage {
    var preferenceWritesRemaining: Int?
    private var savedPreferences: Data?
    var preferences: Data? {
        get { savedPreferences }
        set {
            if let remaining = preferenceWritesRemaining {
                guard remaining > 0 else { return }
                preferenceWritesRemaining = remaining - 1
            }
            savedPreferences = newValue
        }
    }
    var secret: Data?
    var failWrite = false
    var failDelete = false

    func readCredential() throws -> Data? { secret }
    func writeCredential(_ data: Data?) throws {
        if failWrite || (data == nil && failDelete) { throw CloudError.storage }
        secret = data
    }
}
