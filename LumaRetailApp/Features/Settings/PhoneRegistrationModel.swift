import Combine
import Foundation
import LumaDomain
import LumaStore
#if canImport(Network)
import Network
#endif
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
    private var flushTask: Task<Void, Never>?
    #if canImport(Network)
    private var connectivityWatcher: PhoneConnectivityWatcher?
    #endif

    init(
        stateURL: URL? = nil,
        transport: any PhoneRegistrationTransport = StubPhoneRegistrationTransport(simulatedOffline: true),
        secretStore: any PhoneRegistrationSecretStore = KeychainPhoneSecretStore(),
        defaults: UserDefaults = .standard,
        monitorConnectivity: Bool = true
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
        #if canImport(Network)
        if monitorConnectivity {
            self.connectivityWatcher = PhoneConnectivityWatcher { [weak self] in
                self?.scheduleFlush()
            }
        }
        #endif
    }

    /// Saves the preference locally without blocking on any endpoint latency,
    /// then schedules an asynchronous flush pass (even if one is already running,
    /// a follow-up flush is triggered automatically if pending work remains).
    func syncPreference(phone: String?, consented: Bool) async {
        let updated = await coordinator.applyPreference(rawPhone: phone, consented: consented)
        apply(updated)
        if updated.pendingAction != nil {
            scheduleFlush(ignoreBackoff: updated.nextRetryAtMs == nil)
        }
    }

    func withdrawConsent() async {
        let updated = await coordinator.withdrawConsent()
        apply(updated)
        if updated.pendingAction != nil {
            scheduleFlush(ignoreBackoff: updated.nextRetryAtMs == nil)
        }
    }

    /// Fires a non-blocking flush on startup, foreground activation, or connectivity
    /// recovery. Obeys `nextRetryAtMs` backoff and single-flight deduplication, and
    /// schedules one follow-up pass if immediate pending work remains afterwards.
    func scheduleFlush(ignoreBackoff: Bool = false) {
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.flushTask = nil }
            let snapshot = await self.coordinator.flushIfNeeded(ignoreBackoff: ignoreBackoff)
            self.apply(snapshot)
            if snapshot.pendingAction != nil && snapshot.nextRetryAtMs == nil {
                Task { @MainActor [weak self] in
                    self?.scheduleFlush()
                }
            }
        }
    }

    func flushPendingIfNeeded(ignoreBackoff: Bool = false) async {
        let updated = await coordinator.flushIfNeeded(ignoreBackoff: ignoreBackoff)
        apply(updated)
    }

    func resetAfterRestore() async {
        flushTask?.cancel()
        flushTask = nil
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

    private nonisolated static func saveSnapshot(_ snapshot: PhoneRegistrationStateSnapshot, to url: URL?) {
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

#if canImport(Network)
private final class PhoneConnectivityWatcher: @unchecked Sendable {
    private let monitor = NWPathMonitor()

    init(onSatisfiedTransition: @escaping @MainActor @Sendable () -> Void) {
        var wasSatisfied: Bool?
        monitor.pathUpdateHandler = { path in
            let isSatisfied = path.status == .satisfied
            let transitioned = isSatisfied && (wasSatisfied != true)
            wasSatisfied = isSatisfied
            guard transitioned else { return }
            Task { @MainActor in
                onSatisfiedTransition()
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.lumaretail.phone.connectivity"))
    }

    deinit {
        monitor.cancel()
    }
}
#endif
