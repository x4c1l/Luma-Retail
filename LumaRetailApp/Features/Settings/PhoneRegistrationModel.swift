import Combine
import Foundation
import LumaDomain
import LumaStore
#if canImport(Security)
import Security
#endif

/// Keychain-backed secret storage for scoped phone registration credentials and
/// nonce proofs (Technical Requirements §7). Keeps credentials out of UserDefaults,
/// SQLite, `.lumabackup`, and logs.
actor KeychainPhoneSecretStore: PhoneRegistrationSecretStore {
    private let service = "com.lumaretail.phone-registration"

    func saveSecret(_ value: String, forKey key: String) async {
        #if canImport(Security)
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
        #endif
    }

    func loadSecret(forKey key: String) async -> String? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
        #else
        return nil
        #endif
    }

    func deleteSecret(forKey key: String) async {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }
}

/// App coordinator for optional store phone consent & queued stub transmission
/// (ONB-03, Technical Requirements §7). Runs strictly non-blocking so local setup,
/// checkout, and settings never wait on connectivity or backend availability.
@MainActor
final class PhoneRegistrationModel: ObservableObject {
    @Published private(set) var status: PhoneRegistrationStatus = .localOnly
    @Published private(set) var isConsented = false

    private let coordinator: PhoneRegistrationCoordinator
    private let defaults: UserDefaults

    init(
        stateURL: URL? = nil,
        transport: any PhoneRegistrationTransport = StubPhoneRegistrationTransport(simulatedOffline: true),
        secretStore: any PhoneRegistrationSecretStore = KeychainPhoneSecretStore(),
        defaults: UserDefaults = .standard
    ) {
        self.defaults = defaults
        let targetURL = stateURL ?? Self.defaultStateURL()
        let loaded = Self.loadSnapshot(from: targetURL)
        self.status = loaded.status
        self.isConsented = loaded.isConsented
        self.coordinator = PhoneRegistrationCoordinator(
            initialState: loaded,
            transport: transport,
            secretStore: secretStore,
            persistSnapshot: { snapshot in
                Self.saveSnapshot(snapshot, to: targetURL)
            }
        )
    }

    func syncPreference(phone: String?, consented: Bool) async {
        let updated = await coordinator.applyPreference(rawPhone: phone, consented: consented)
        apply(updated)
        if updated.pendingAction != nil {
            let flushed = await coordinator.flushIfNeeded()
            apply(flushed)
        }
    }

    func withdrawConsent() async {
        let updated = await coordinator.withdrawConsent()
        apply(updated)
        if updated.pendingAction != nil {
            let flushed = await coordinator.flushIfNeeded(ignoreBackoff: true)
            apply(flushed)
        }
    }

    func flushPendingIfNeeded() async {
        let updated = await coordinator.flushIfNeeded()
        apply(updated)
    }

    func resetAfterRestore() async {
        await coordinator.resetForBackupRestore()
        let updated = await coordinator.currentSnapshot()
        apply(updated)
    }

    private func apply(_ snapshot: PhoneRegistrationStateSnapshot) {
        isConsented = snapshot.isConsented
        status = snapshot.status
        defaults.set(snapshot.isConsented, forKey: BackupRestoreModel.phoneConsentDefaultsKey)
    }

    private static func defaultStateURL() -> URL? {
        guard let dir = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            return nil
        }
        return dir
            .appendingPathComponent("LumaRetail", isDirectory: true)
            .appendingPathComponent("phone-registration-state.json")
    }

    private static func loadSnapshot(from url: URL?) -> PhoneRegistrationStateSnapshot {
        guard let url, let data = try? Data(contentsOf: url) else {
            return PhoneRegistrationStateSnapshot()
        }
        return (try? JSONDecoder().decode(PhoneRegistrationStateSnapshot.self, from: data))
            ?? PhoneRegistrationStateSnapshot()
    }

    private static func saveSnapshot(_ snapshot: PhoneRegistrationStateSnapshot, to url: URL?) {
        guard let url else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: .atomic)
        #endif
    }
}
