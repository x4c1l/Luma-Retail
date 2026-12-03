import Foundation

/// Normalizes optional Indonesian retail phone numbers to E.164 without storing
/// formatting separators or exposing raw numbers in logs (Technical Requirements §7).
public enum PhoneCanonicalizer {
    public static let minimumDigits = 6
    public static let maximumDigits = 15

    public static func canonicalize(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789 -+()")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }

        let hasLeadingPlus = trimmed.hasPrefix("+")
        let plusCount = trimmed.filter { $0 == "+" }.count
        guard plusCount == 0 || (plusCount == 1 && hasLeadingPlus) else {
            return nil
        }

        let digits = String(trimmed.filter(\.isNumber))
        guard (minimumDigits...maximumDigits).contains(digits.count) else {
            return nil
        }

        if hasLeadingPlus {
            // E.164 country codes never begin with 0 (NC-02).
            guard !digits.hasPrefix("0") else {
                return nil
            }
            return "+\(digits)"
        }
        if digits.hasPrefix("0") {
            let subscriber = String(digits.dropFirst())
            guard !subscriber.isEmpty else { return nil }
            let canonicalDigits = "62\(subscriber)"
            guard canonicalDigits.count <= maximumDigits else { return nil }
            return "+\(canonicalDigits)"
        }
        if digits.hasPrefix("62") {
            return "+\(digits)"
        }
        return "+\(digits)"
    }
}

/// Approved purpose copy and version carried with consented phone submissions.
public struct PhoneRegistrationConsentMetadata: Codable, Equatable, Sendable {
    public static let currentPurposeVersion = "v1-shop-contact-2026-12"
    public static let approvedPurposeSummary =
        "Nomor telepon hanya dipakai tim Luma untuk informasi pembaruan dan dukungan toko yang disetujui. Data penjualan, stok, dan struk tidak pernah ikut dikirim."

    public let purposeVersion: String
    public let consentedAtMs: Int64

    public init(
        purposeVersion: String = PhoneRegistrationConsentMetadata.currentPurposeVersion,
        consentedAtMs: Int64
    ) {
        self.purposeVersion = purposeVersion
        self.consentedAtMs = consentedAtMs
    }
}

/// Owner-visible status for optional phone sharing. Intentionally omits tokens,
/// registration IDs, nonces, and raw numbers.
public enum PhoneRegistrationStatus: Codable, Equatable, Sendable {
    case localOnly
    case pendingUpload(attemptCount: Int)
    case registered(revision: Int)
    case pendingWithdrawal
    case withdrawn
    case failedTerminal(message: String)

    public var ownerSummary: String {
        switch self {
        case .localOnly:
            return "Hanya disimpan di perangkat ini."
        case .pendingUpload(let attemptCount):
            if attemptCount > 0 {
                return "Menunggu koneksi/endpoint untuk mengirim nomor (percobaan ke-\(attemptCount)). Fitur toko tetap berjalan normal."
            }
            return "Antrean pengiriman tersimpan secara offline. Akan dikirim saat terhubung."
        case .registered:
            return "Nomor terdaftar sesuai persetujuan. Anda bisa mencabut persetujuan kapan saja."
        case .pendingWithdrawal:
            return "Pencabutan persetujuan sedang diproses dan pengiriman baru dihentikan."
        case .withdrawn:
            return "Persetujuan dicabut. Nomor tetap hanya di perangkat ini."
        case .failedTerminal(let message):
            return message
        }
    }
}

// MARK: - Wire Contract (Technical Requirements §7)

public struct PhoneCreateRequest: Equatable, Sendable {
    public let canonicalPhone: String
    public let consentPurposeVersion: String
    public let consentedAtMs: Int64
    public let idempotencyKey: String
    public let registrationNonceSecret: String

    public init(
        canonicalPhone: String,
        consentPurposeVersion: String,
        consentedAtMs: Int64,
        idempotencyKey: String,
        registrationNonceSecret: String
    ) {
        self.canonicalPhone = canonicalPhone
        self.consentPurposeVersion = consentPurposeVersion
        self.consentedAtMs = consentedAtMs
        self.idempotencyKey = idempotencyKey
        self.registrationNonceSecret = registrationNonceSecret
    }
}

public struct PhoneCreateResponse: Equatable, Sendable {
    public let registrationID: String
    public let updateCredential: String

    public init(registrationID: String, updateCredential: String) {
        self.registrationID = registrationID
        self.updateCredential = updateCredential
    }
}

public struct PhoneUpdateRequest: Equatable, Sendable {
    public let registrationID: String
    public let updateCredential: String
    public let canonicalPhone: String
    public let revision: Int
    public let idempotencyKey: String

    public init(
        registrationID: String,
        updateCredential: String,
        canonicalPhone: String,
        revision: Int,
        idempotencyKey: String
    ) {
        self.registrationID = registrationID
        self.updateCredential = updateCredential
        self.canonicalPhone = canonicalPhone
        self.revision = revision
        self.idempotencyKey = idempotencyKey
    }
}

public struct PhoneDeleteRequest: Equatable, Sendable {
    public let registrationID: String
    public let updateCredential: String
    public let idempotencyKey: String

    public init(
        registrationID: String,
        updateCredential: String,
        idempotencyKey: String
    ) {
        self.registrationID = registrationID
        self.updateCredential = updateCredential
        self.idempotencyKey = idempotencyKey
    }
}

public enum PhoneRegistrationTransportError: Error, Equatable, Sendable {
    /// Network down, timeout, HTTP 5xx, or HTTP 429 — eligible for backoff retry.
    case transient(String)
    /// HTTP 400/401/403 — separated from transient retries; never blocks local flows.
    case terminal(String)
    /// HTTP 404 — treated as safe idempotent completion on DELETE.
    case notFound
}

public protocol PhoneRegistrationTransport: Sendable {
    func create(_ request: PhoneCreateRequest) async throws -> PhoneCreateResponse
    func update(_ request: PhoneUpdateRequest) async throws
    func delete(_ request: PhoneDeleteRequest) async throws
}

/// Separate secret storage for scoped update credentials and registration nonce
/// proofs so secrets stay outside `.lumabackup` and application logs.
public protocol PhoneRegistrationSecretStore: Sendable {
    func saveSecret(_ value: String, forKey key: String) async
    func loadSecret(forKey key: String) async -> String?
    func deleteSecret(forKey key: String) async
}

public actor InMemoryPhoneRegistrationSecretStore: PhoneRegistrationSecretStore {
    private var secrets: [String: String] = [:]

    public init() {}

    public func saveSecret(_ value: String, forKey key: String) async {
        secrets[key] = value
    }

    public func loadSecret(forKey key: String) async -> String? {
        secrets[key]
    }

    public func deleteSecret(forKey key: String) async {
        secrets.removeValue(forKey: key)
    }
}

/// Capped exponential backoff with deterministic/injected jitter.
public struct PhoneBackoffPolicy: Equatable, Sendable {
    public let baseDelaySeconds: TimeInterval
    public let maxDelaySeconds: TimeInterval
    public let maxJitterSeconds: TimeInterval

    public init(
        baseDelaySeconds: TimeInterval = 5,
        maxDelaySeconds: TimeInterval = 300,
        maxJitterSeconds: TimeInterval = 3
    ) {
        self.baseDelaySeconds = baseDelaySeconds
        self.maxDelaySeconds = maxDelaySeconds
        self.maxJitterSeconds = maxJitterSeconds
    }

    public func delay(forAttempt attempt: Int, jitterUnit: Double) -> TimeInterval {
        let clampedAttempt = max(0, min(attempt - 1, 20))
        let exponential = min(
            maxDelaySeconds,
            baseDelaySeconds * pow(2.0, Double(clampedAttempt))
        )
        let boundedUnit = max(0, min(jitterUnit, 1))
        return exponential + (boundedUnit * maxJitterSeconds)
    }
}

/// Persisted queue/registration state kept separate from core `luma.sqlite` business
/// tables so `.lumabackup` exports and restores never transfer installation tokens.
public struct PhoneRegistrationStateSnapshot: Codable, Equatable, Sendable {
    public enum PendingAction: String, Codable, Equatable, Sendable {
        case create
        case update
        case delete
        case reconcileCreateThenDelete
    }

    public var isConsented: Bool
    public var canonicalPhone: String?
    public var consentMetadata: PhoneRegistrationConsentMetadata?
    public var registrationID: String?
    /// Latest revision acknowledged by the server (0 before create ack).
    public var revision: Int
    /// Last canonical phone acknowledged by the server.
    public var acknowledgedPhone: String?
    public var pendingAction: PendingAction?
    /// Exact payload locked to the pending/in-flight create or update request.
    public var pendingPhone: String?
    public var pendingConsentMetadata: PhoneRegistrationConsentMetadata?
    public var pendingRevision: Int?
    public var pendingIdempotencyKey: String?
    public var attemptCount: Int
    public var nextRetryAtMs: Int64?
    public var withdrawalEpoch: Int
    public var hasAmbiguousCreate: Bool
    /// Remains true while a revoked registration's reconcile/delete lifecycle has not completed.
    public var hasUnresolvedRevocation: Bool
    public var status: PhoneRegistrationStatus

    private enum CodingKeys: String, CodingKey {
        case isConsented
        case canonicalPhone
        case consentMetadata
        case registrationID
        case revision
        case acknowledgedPhone
        case pendingAction
        case pendingPhone
        case pendingConsentMetadata
        case pendingRevision
        case pendingIdempotencyKey
        case attemptCount
        case nextRetryAtMs
        case withdrawalEpoch
        case hasAmbiguousCreate
        case hasUnresolvedRevocation
        case status
    }

    public init(
        isConsented: Bool = false,
        canonicalPhone: String? = nil,
        consentMetadata: PhoneRegistrationConsentMetadata? = nil,
        registrationID: String? = nil,
        revision: Int = 0,
        acknowledgedPhone: String? = nil,
        pendingAction: PendingAction? = nil,
        pendingPhone: String? = nil,
        pendingConsentMetadata: PhoneRegistrationConsentMetadata? = nil,
        pendingRevision: Int? = nil,
        pendingIdempotencyKey: String? = nil,
        attemptCount: Int = 0,
        nextRetryAtMs: Int64? = nil,
        withdrawalEpoch: Int = 0,
        hasAmbiguousCreate: Bool = false,
        hasUnresolvedRevocation: Bool = false,
        status: PhoneRegistrationStatus = .localOnly
    ) {
        self.isConsented = isConsented
        self.canonicalPhone = canonicalPhone
        self.consentMetadata = consentMetadata
        self.registrationID = registrationID
        self.revision = revision
        self.acknowledgedPhone = acknowledgedPhone
        self.pendingAction = pendingAction
        self.pendingPhone = pendingPhone
        self.pendingConsentMetadata = pendingConsentMetadata
        self.pendingRevision = pendingRevision
        self.pendingIdempotencyKey = pendingIdempotencyKey
        self.attemptCount = attemptCount
        self.nextRetryAtMs = nextRetryAtMs
        self.withdrawalEpoch = withdrawalEpoch
        self.hasAmbiguousCreate = hasAmbiguousCreate
        self.hasUnresolvedRevocation =
            hasUnresolvedRevocation
            || pendingAction == .delete
            || pendingAction == .reconcileCreateThenDelete
        self.status = status
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let pendingAction = try container.decodeIfPresent(PendingAction.self, forKey: .pendingAction)
        let explicitRevocation = try container.decodeIfPresent(Bool.self, forKey: .hasUnresolvedRevocation) ?? false
        self.isConsented = try container.decode(Bool.self, forKey: .isConsented)
        self.canonicalPhone = try container.decodeIfPresent(String.self, forKey: .canonicalPhone)
        self.consentMetadata = try container.decodeIfPresent(PhoneRegistrationConsentMetadata.self, forKey: .consentMetadata)
        self.registrationID = try container.decodeIfPresent(String.self, forKey: .registrationID)
        self.revision = try container.decode(Int.self, forKey: .revision)
        self.acknowledgedPhone = try container.decodeIfPresent(String.self, forKey: .acknowledgedPhone)
        self.pendingAction = pendingAction
        self.pendingPhone = try container.decodeIfPresent(String.self, forKey: .pendingPhone)
        self.pendingConsentMetadata = try container.decodeIfPresent(PhoneRegistrationConsentMetadata.self, forKey: .pendingConsentMetadata)
        self.pendingRevision = try container.decodeIfPresent(Int.self, forKey: .pendingRevision)
        self.pendingIdempotencyKey = try container.decodeIfPresent(String.self, forKey: .pendingIdempotencyKey)
        self.attemptCount = try container.decode(Int.self, forKey: .attemptCount)
        self.nextRetryAtMs = try container.decodeIfPresent(Int64.self, forKey: .nextRetryAtMs)
        self.withdrawalEpoch = try container.decode(Int.self, forKey: .withdrawalEpoch)
        self.hasAmbiguousCreate = try container.decode(Bool.self, forKey: .hasAmbiguousCreate)
        self.hasUnresolvedRevocation =
            explicitRevocation
            || pendingAction == .delete
            || pendingAction == .reconcileCreateThenDelete
        self.status = try container.decode(PhoneRegistrationStatus.self, forKey: .status)
    }
}

/// Offline-first queue & revocation state machine (PRD ONB-03, TR §7).
public actor PhoneRegistrationCoordinator {
    public static let nonceSecretKey = "luma.phone.registration_nonce"
    public static let credentialSecretKey = "luma.phone.update_credential"

    private var state: PhoneRegistrationStateSnapshot
    private let transport: any PhoneRegistrationTransport
    private let secretStore: any PhoneRegistrationSecretStore
    private let backoff: PhoneBackoffPolicy
    private let jitterProvider: @Sendable () -> Double
    private let persistSnapshot: (@Sendable (PhoneRegistrationStateSnapshot) async -> Void)?

    private var isFlushing = false
    private var isMutatingState = false
    private var stateMutationWaiters: [CheckedContinuation<Void, Never>] = []
    private var activePersistTask: Task<Void, Never>?
    private var createInFlightEpoch: Int?
    private var updateInFlightEpoch: Int?
    private var deleteInFlightEpoch: Int?
    private var reconcileInFlightEpoch: Int?
    private var restoreGeneration = 0

    private struct FlushStepSnapshot: Sendable {
        let action: PhoneRegistrationStateSnapshot.PendingAction
        let attemptCount: Int
        let pendingIdempotencyKey: String?
        let pendingPhone: String?
        let pendingRevision: Int?
    }

    private struct PreparedCreate: Sendable {
        let phone: String
        let meta: PhoneRegistrationConsentMetadata
        let idempotencyKey: String
        let nonce: String
        let startedWithdrawalEpoch: Int
        let startedRestoreGeneration: Int
    }

    private struct PreparedUpdate: Sendable {
        let registrationID: String
        let credential: String
        let phone: String
        let targetRevision: Int
        let idempotencyKey: String
        let startedWithdrawalEpoch: Int
        let startedRestoreGeneration: Int
    }

    private struct PreparedReconcile: Sendable {
        let phone: String
        let meta: PhoneRegistrationConsentMetadata
        let idempotencyKey: String
        let nonce: String
        let startedRestoreGeneration: Int
    }

    private struct PreparedDelete: Sendable {
        let registrationID: String
        let credential: String
        let idempotencyKey: String
        let startedRestoreGeneration: Int
    }

    private func withStateMutationLock<T: Sendable>(_ operation: () async -> T) async -> T {
        if isMutatingState {
            await withCheckedContinuation { continuation in
                stateMutationWaiters.append(continuation)
            }
        }
        isMutatingState = true
        defer {
            if !stateMutationWaiters.isEmpty {
                let next = stateMutationWaiters.removeFirst()
                next.resume()
            } else {
                isMutatingState = false
            }
        }
        return await operation()
    }

    private func persistState() async {
        guard let persistSnapshot else { return }
        let snapshot = state
        let previousPersist = activePersistTask
        let task = Task.detached { [persistSnapshot, snapshot, previousPersist] in
            _ = await previousPersist?.value
            await persistSnapshot(snapshot)
        }
        activePersistTask = task
        await task.value
        if activePersistTask == task {
            activePersistTask = nil
        }
    }

    public init(
        initialState: PhoneRegistrationStateSnapshot = PhoneRegistrationStateSnapshot(),
        transport: any PhoneRegistrationTransport,
        secretStore: any PhoneRegistrationSecretStore,
        backoff: PhoneBackoffPolicy = PhoneBackoffPolicy(),
        jitterProvider: @escaping @Sendable () -> Double = { Double.random(in: 0...1) },
        persistSnapshot: (@Sendable (PhoneRegistrationStateSnapshot) async -> Void)? = nil
    ) {
        self.state = initialState
        self.transport = transport
        self.secretStore = secretStore
        self.backoff = backoff
        self.jitterProvider = jitterProvider
        self.persistSnapshot = persistSnapshot
    }

    public func currentSnapshot() -> PhoneRegistrationStateSnapshot {
        state
    }

    public func currentStatus() -> PhoneRegistrationStatus {
        state.status
    }

    /// Updates the owner's consent preference and optional phone number.
    /// Turning consent off or clearing the phone invokes local withdrawal immediately.
    /// Edits saved during an in-flight create or update update desired state without
    /// mutating the active wire payload/key/nonce and trigger automatic follow-up sync.
    public func applyPreference(
        rawPhone: String?,
        consented: Bool,
        now: Date = Date()
    ) async -> PhoneRegistrationStateSnapshot {
        await withStateMutationLock {
            await performApplyPreference(rawPhone: rawPhone, consented: consented, now: now)
        }
    }

    private func performApplyPreference(
        rawPhone: String?,
        consented: Bool,
        now: Date
    ) async -> PhoneRegistrationStateSnapshot {
        let canonical = PhoneCanonicalizer.canonicalize(rawPhone)
        guard consented, let canonical else {
            return await performWithdrawConsent(now: now)
        }

        let newMeta = PhoneRegistrationConsentMetadata(
            consentedAtMs: Int64(now.timeIntervalSince1970 * 1000)
        )

        // NC-06: If an old registration's reconcile or DELETE has not completed yet,
        // save the owner's new consent preference locally without replacing the
        // pending revocation payload, key, nonce, or backoff schedule.
        let isRevocationCleanupPending =
            state.pendingAction == .reconcileCreateThenDelete
            || state.pendingAction == .delete
            || reconcileInFlightEpoch != nil
            || deleteInFlightEpoch != nil
            || state.hasUnresolvedRevocation

        if isRevocationCleanupPending {
            state.isConsented = true
            state.canonicalPhone = canonical
            state.consentMetadata = newMeta
            state.hasUnresolvedRevocation = true

            if state.pendingAction == nil && reconcileInFlightEpoch == nil && deleteInFlightEpoch == nil {
                if state.registrationID != nil {
                    state.pendingAction = .delete
                    state.pendingPhone = nil
                    state.pendingRevision = nil
                    state.pendingConsentMetadata = nil
                    if state.pendingIdempotencyKey == nil {
                        state.pendingIdempotencyKey = UUID().uuidString
                    }
                } else {
                    state.pendingAction = .reconcileCreateThenDelete
                    if state.pendingPhone == nil { state.pendingPhone = canonical }
                    if state.pendingConsentMetadata == nil { state.pendingConsentMetadata = newMeta }
                    if state.pendingIdempotencyKey == nil {
                        state.pendingIdempotencyKey = UUID().uuidString
                    }
                    if await secretStore.loadSecret(forKey: Self.nonceSecretKey) == nil {
                        await secretStore.saveSecret(UUID().uuidString, forKey: Self.nonceSecretKey)
                    }
                }
            }

            state.status = .pendingUpload(attemptCount: state.attemptCount)
            await persistState()
            return state
        }

        // If already synced to this exact number and consent is still on with nothing pending,
        // avoid inventing a redundant revision/PUT on plain profile saves.
        if state.isConsented,
           state.registrationID != nil,
           state.pendingAction == nil,
           !state.hasUnresolvedRevocation,
           state.acknowledgedPhone == canonical,
           canonical == state.canonicalPhone {
            return state
        }

        state.isConsented = true
        state.canonicalPhone = canonical
        state.consentMetadata = newMeta

        if state.registrationID != nil {
            if updateInFlightEpoch != nil {
                // Keep active PUT payload/key/revision frozen; follow-up pass will detect
                // `canonicalPhone != sentPhone` and queue monotonic revision + 1 automatically.
                state.status = .pendingUpload(attemptCount: state.attemptCount)
            } else {
                let nextRevision = max(state.revision + 1, (state.pendingRevision ?? state.revision) + 1)
                state.pendingAction = .update
                state.pendingPhone = canonical
                state.pendingConsentMetadata = newMeta
                state.pendingRevision = nextRevision
                state.pendingIdempotencyKey = UUID().uuidString
                state.nextRetryAtMs = nil
                state.attemptCount = 0
                state.status = .pendingUpload(attemptCount: 0)
            }
        } else {
            let createLocked =
                createInFlightEpoch != nil
                || state.hasAmbiguousCreate
                || state.attemptCount > 0

            if state.pendingAction != .create || state.pendingIdempotencyKey == nil {
                state.pendingIdempotencyKey = UUID().uuidString
                await secretStore.saveSecret(
                    UUID().uuidString,
                    forKey: Self.nonceSecretKey
                )
            }
            if !createLocked {
                state.pendingPhone = canonical
                state.pendingConsentMetadata = newMeta
                state.nextRetryAtMs = nil
                state.attemptCount = 0
            } else if state.pendingPhone == nil {
                state.pendingPhone = canonical
                state.pendingConsentMetadata = newMeta
            }
            state.pendingAction = .create
            state.status = .pendingUpload(attemptCount: state.attemptCount)
        }

        await persistState()
        return state
    }

    /// Immediately suppresses pending writes and queues authenticated revocation or
    /// ambiguous-create reconciliation when needed (TR §7 DELETE contract).
    /// When the installation has never consented (`status == .localOnly`), stays `.localOnly` (NC-03).
    /// When revocation/DELETE is already queued, keeps the existing key, nonce, payload, and
    /// backoff schedule untouched even across repeated saves or re-consent cancellation (NC-05, NC-06).
    public func withdrawConsent(now: Date = Date()) async -> PhoneRegistrationStateSnapshot {
        await withStateMutationLock {
            await performWithdrawConsent(now: now)
        }
    }

    private func performWithdrawConsent(now _: Date = Date()) async -> PhoneRegistrationStateSnapshot {
        let hasPendingOrBlockedRevocation =
            state.pendingAction == .delete
            || state.pendingAction == .reconcileCreateThenDelete
            || reconcileInFlightEpoch != nil
            || deleteInFlightEpoch != nil
            || state.hasUnresolvedRevocation

        if hasPendingOrBlockedRevocation {
            if !state.isConsented && state.pendingAction != nil {
                await persistState()
                return state
            }
            state.isConsented = false
            state.hasUnresolvedRevocation = true
            if state.pendingAction == nil && reconcileInFlightEpoch == nil && deleteInFlightEpoch == nil {
                if state.registrationID != nil {
                    state.pendingAction = .delete
                    state.pendingPhone = nil
                    state.pendingRevision = nil
                    state.pendingConsentMetadata = nil
                    if state.pendingIdempotencyKey == nil {
                        state.pendingIdempotencyKey = UUID().uuidString
                    }
                } else {
                    state.pendingAction = .reconcileCreateThenDelete
                    if state.pendingPhone == nil { state.pendingPhone = state.canonicalPhone }
                    if state.pendingConsentMetadata == nil { state.pendingConsentMetadata = state.consentMetadata }
                    if state.pendingIdempotencyKey == nil {
                        state.pendingIdempotencyKey = UUID().uuidString
                    }
                    if await secretStore.loadSecret(forKey: Self.nonceSecretKey) == nil {
                        await secretStore.saveSecret(UUID().uuidString, forKey: Self.nonceSecretKey)
                    }
                }
            }
            state.status = .pendingWithdrawal
            await persistState()
            return state
        }

        let hadPriorConsentOrQueue =
            state.isConsented
            || state.registrationID != nil
            || state.pendingAction != nil
            || createInFlightEpoch != nil
            || updateInFlightEpoch != nil
            || state.hasAmbiguousCreate

        state.isConsented = false
        state.nextRetryAtMs = nil
        state.attemptCount = 0

        guard hadPriorConsentOrQueue else {
            await persistState()
            return state
        }

        state.withdrawalEpoch += 1

        if state.registrationID != nil {
            state.hasUnresolvedRevocation = true
            state.pendingAction = .delete
            state.pendingPhone = nil
            state.pendingRevision = nil
            state.pendingConsentMetadata = nil
            state.pendingIdempotencyKey = UUID().uuidString
            state.status = .pendingWithdrawal
        } else if createInFlightEpoch != nil || state.hasAmbiguousCreate {
            // Preserve original pendingPhone, idempotencyKey, and nonce so ambiguous create
            // is reconciled and deleted cleanly before discarding the queue item.
            state.hasUnresolvedRevocation = true
            state.pendingAction = .reconcileCreateThenDelete
            state.status = .pendingWithdrawal
        } else {
            state.hasUnresolvedRevocation = false
            state.pendingAction = nil
            state.pendingPhone = nil
            state.pendingRevision = nil
            state.pendingConsentMetadata = nil
            state.pendingIdempotencyKey = nil
            state.hasAmbiguousCreate = false
            await secretStore.deleteSecret(forKey: Self.nonceSecretKey)
            await secretStore.deleteSecret(forKey: Self.credentialSecretKey)
            state.status = .withdrawn
        }

        await persistState()
        return state
    }

    /// Clears installation registration queue and credentials after a `.lumabackup` restore
    /// so restored backups keep consent OFF until explicitly granted again (TR §6.4).
    public func resetForBackupRestore() async {
        await withStateMutationLock {
            restoreGeneration += 1
            let nextWithdrawalEpoch = state.withdrawalEpoch + 1
            state = PhoneRegistrationStateSnapshot(
                withdrawalEpoch: nextWithdrawalEpoch,
                status: .localOnly
            )
            createInFlightEpoch = nil
            updateInFlightEpoch = nil
            deleteInFlightEpoch = nil
            reconcileInFlightEpoch = nil
            await secretStore.deleteSecret(forKey: Self.nonceSecretKey)
            await secretStore.deleteSecret(forKey: Self.credentialSecretKey)
            await persistState()
        }
    }

    /// Processes queued work one active request at a time. Automatically chains any
    /// immediate follow-up work (e.g., phone edited during an in-flight create/update,
    /// or withdrawal while in flight) while stopping as soon as backoff is scheduled.
    public func flushIfNeeded(
        now: Date = Date(),
        ignoreBackoff: Bool = false
    ) async -> PhoneRegistrationStateSnapshot {
        guard !isFlushing else { return state }
        let startStep: FlushStepSnapshot? = await withStateMutationLock {
            guard !isFlushing else { return nil }
            guard let action = state.pendingAction else { return nil }

            let initialNowMs = Int64(now.timeIntervalSince1970 * 1000)
            if !ignoreBackoff, let retryAt = state.nextRetryAtMs, initialNowMs < retryAt {
                return nil
            }

            isFlushing = true
            // Backoff gate has passed (or was bypassed): clear stale scheduled retry
            // so the upcoming step runs; if a step fails transiently, `scheduleRetry`
            // sets `nextRetryAtMs` again and exits this loop cleanly.
            state.nextRetryAtMs = nil
            return FlushStepSnapshot(
                action: action,
                attemptCount: state.attemptCount,
                pendingIdempotencyKey: state.pendingIdempotencyKey,
                pendingPhone: state.pendingPhone,
                pendingRevision: state.pendingRevision
            )
        }
        guard var currentStep = startStep else { return state }
        defer { isFlushing = false }

        while true {
            let stepNowMs = Int64(now.timeIntervalSince1970 * 1000)
            switch currentStep.action {
            case .create:
                await performCreate(nowMs: stepNowMs)
            case .update:
                await performUpdate(nowMs: stepNowMs)
            case .delete:
                await performDelete(nowMs: stepNowMs)
            case .reconcileCreateThenDelete:
                await performReconcileCreateThenDelete(nowMs: stepNowMs)
            }

            let nextStep: FlushStepSnapshot? = await withStateMutationLock {
                if state.nextRetryAtMs != nil {
                    isFlushing = false
                    return nil
                }
                let progressed =
                    state.pendingAction != currentStep.action
                    || state.pendingIdempotencyKey != currentStep.pendingIdempotencyKey
                    || state.pendingPhone != currentStep.pendingPhone
                    || state.pendingRevision != currentStep.pendingRevision
                    || state.attemptCount != currentStep.attemptCount
                guard progressed, let nextAction = state.pendingAction else {
                    isFlushing = false
                    return nil
                }
                return FlushStepSnapshot(
                    action: nextAction,
                    attemptCount: state.attemptCount,
                    pendingIdempotencyKey: state.pendingIdempotencyKey,
                    pendingPhone: state.pendingPhone,
                    pendingRevision: state.pendingRevision
                )
            }
            guard let nextStep else { break }
            currentStep = nextStep
        }

        return state
    }

    private func performCreate(nowMs: Int64) async {
        let prepared: PreparedCreate? = await withStateMutationLock {
            guard
                state.isConsented,
                let phone = state.pendingPhone ?? state.canonicalPhone,
                let meta = state.pendingConsentMetadata ?? state.consentMetadata,
                let idempotencyKey = state.pendingIdempotencyKey
            else {
                return nil
            }
            if state.pendingPhone == nil { state.pendingPhone = phone }
            if state.pendingConsentMetadata == nil { state.pendingConsentMetadata = meta }

            let startedRestoreGeneration = restoreGeneration
            let nonce: String
            if let existingNonce = await secretStore.loadSecret(forKey: Self.nonceSecretKey) {
                guard restoreGeneration == startedRestoreGeneration else { return nil }
                nonce = existingNonce
            } else {
                guard restoreGeneration == startedRestoreGeneration else { return nil }
                nonce = UUID().uuidString
                await secretStore.saveSecret(nonce, forKey: Self.nonceSecretKey)
            }

            let startedWithdrawalEpoch = state.withdrawalEpoch
            createInFlightEpoch = startedWithdrawalEpoch
            return PreparedCreate(
                phone: phone,
                meta: meta,
                idempotencyKey: idempotencyKey,
                nonce: nonce,
                startedWithdrawalEpoch: startedWithdrawalEpoch,
                startedRestoreGeneration: startedRestoreGeneration
            )
        }
        guard let prepared else { return }

        let outcome: Result<PhoneCreateResponse, Error>
        do {
            let response = try await transport.create(
                PhoneCreateRequest(
                    canonicalPhone: prepared.phone,
                    consentPurposeVersion: prepared.meta.purposeVersion,
                    consentedAtMs: prepared.meta.consentedAtMs,
                    idempotencyKey: prepared.idempotencyKey,
                    registrationNonceSecret: prepared.nonce
                )
            )
            outcome = .success(response)
        } catch {
            outcome = .failure(error)
        }

        await withStateMutationLock {
            defer {
                if restoreGeneration == prepared.startedRestoreGeneration,
                   createInFlightEpoch == prepared.startedWithdrawalEpoch {
                    createInFlightEpoch = nil
                }
            }
            guard restoreGeneration == prepared.startedRestoreGeneration else { return }

            switch outcome {
            case .success(let response):
                state.registrationID = response.registrationID
                await secretStore.saveSecret(
                    response.updateCredential,
                    forKey: Self.credentialSecretKey
                )
                state.hasAmbiguousCreate = false
                state.acknowledgedPhone = prepared.phone
                state.revision = max(1, state.revision)

                // Anti-resurrection invariant: if consent was withdrawn while create was
                // in flight, transition straight to authenticated DELETE, never `.registered`.
                if !state.isConsented || state.withdrawalEpoch != prepared.startedWithdrawalEpoch {
                    state.hasUnresolvedRevocation = true
                    state.pendingAction = .delete
                    state.pendingPhone = nil
                    state.pendingRevision = nil
                    state.pendingConsentMetadata = nil
                    state.pendingIdempotencyKey = UUID().uuidString
                    state.nextRetryAtMs = nil
                    state.attemptCount = 0
                    state.status = state.isConsented ? .pendingUpload(attemptCount: 0) : .pendingWithdrawal
                    await persistState()
                    return
                }

                // NC-04: If owner saved a newer phone while create was in flight (or during retry),
                // queue a monotonic revision-2 update immediately rather than dropping the edit.
                if let desiredPhone = state.canonicalPhone, desiredPhone != prepared.phone {
                    state.pendingAction = .update
                    state.pendingPhone = desiredPhone
                    state.pendingConsentMetadata = state.consentMetadata
                    state.pendingRevision = state.revision + 1
                    state.pendingIdempotencyKey = UUID().uuidString
                    state.nextRetryAtMs = nil
                    state.attemptCount = 0
                    state.status = .pendingUpload(attemptCount: 0)
                    await persistState()
                    return
                }

                state.pendingAction = nil
                state.pendingPhone = nil
                state.pendingRevision = nil
                state.pendingConsentMetadata = nil
                state.pendingIdempotencyKey = nil
                state.nextRetryAtMs = nil
                state.attemptCount = 0
                state.status = .registered(revision: state.revision)
            case .failure(let error as PhoneRegistrationTransportError):
                let withdrawnInFlight = !state.isConsented || state.withdrawalEpoch != prepared.startedWithdrawalEpoch
                switch error {
                case .transient:
                    state.hasAmbiguousCreate = true
                    if withdrawnInFlight {
                        state.hasUnresolvedRevocation = true
                        state.pendingAction = .reconcileCreateThenDelete
                        state.status = state.isConsented ? .pendingUpload(attemptCount: state.attemptCount) : .pendingWithdrawal
                    }
                    scheduleRetry(nowMs: nowMs)
                case .terminal(let message):
                    state.hasAmbiguousCreate = false
                    if withdrawnInFlight {
                        await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
                    } else {
                        state.pendingAction = nil
                        state.pendingPhone = nil
                        state.pendingRevision = nil
                        state.pendingConsentMetadata = nil
                        state.pendingIdempotencyKey = nil
                        state.nextRetryAtMs = nil
                        state.status = .failedTerminal(message: message)
                    }
                case .notFound:
                    if withdrawnInFlight {
                        state.hasAmbiguousCreate = false
                        await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
                    } else {
                        scheduleRetry(nowMs: nowMs)
                    }
                }
            case .failure:
                state.hasAmbiguousCreate = true
                if !state.isConsented || state.withdrawalEpoch != prepared.startedWithdrawalEpoch {
                    state.hasUnresolvedRevocation = true
                    state.pendingAction = .reconcileCreateThenDelete
                    state.status = state.isConsented ? .pendingUpload(attemptCount: state.attemptCount) : .pendingWithdrawal
                }
                scheduleRetry(nowMs: nowMs)
            }

            await persistState()
        }
    }

    private func performUpdate(nowMs: Int64) async {
        let prepared: PreparedUpdate? = await withStateMutationLock {
            guard state.isConsented, let registrationID = state.registrationID else {
                return nil
            }
            let startedRestoreGeneration = restoreGeneration
            guard
                let phone = state.pendingPhone ?? state.canonicalPhone,
                let idempotencyKey = state.pendingIdempotencyKey,
                let credential = await secretStore.loadSecret(forKey: Self.credentialSecretKey)
            else {
                if restoreGeneration == startedRestoreGeneration {
                    state.registrationID = nil
                    state.pendingAction = .create
                    state.pendingPhone = state.canonicalPhone
                    state.pendingConsentMetadata = state.consentMetadata
                    state.pendingRevision = nil
                    state.pendingIdempotencyKey = UUID().uuidString
                    state.nextRetryAtMs = nil
                    await persistState()
                }
                return nil
            }

            let targetRevision = state.pendingRevision ?? max(state.revision + 1, 2)
            state.pendingPhone = phone
            state.pendingRevision = targetRevision

            let startedWithdrawalEpoch = state.withdrawalEpoch
            updateInFlightEpoch = startedWithdrawalEpoch
            return PreparedUpdate(
                registrationID: registrationID,
                credential: credential,
                phone: phone,
                targetRevision: targetRevision,
                idempotencyKey: idempotencyKey,
                startedWithdrawalEpoch: startedWithdrawalEpoch,
                startedRestoreGeneration: startedRestoreGeneration
            )
        }
        guard let prepared else { return }

        let outcome: Error?
        do {
            try await transport.update(
                PhoneUpdateRequest(
                    registrationID: prepared.registrationID,
                    updateCredential: prepared.credential,
                    canonicalPhone: prepared.phone,
                    revision: prepared.targetRevision,
                    idempotencyKey: prepared.idempotencyKey
                )
            )
            outcome = nil
        } catch {
            outcome = error
        }

        await withStateMutationLock {
            defer {
                if restoreGeneration == prepared.startedRestoreGeneration,
                   updateInFlightEpoch == prepared.startedWithdrawalEpoch {
                    updateInFlightEpoch = nil
                }
            }
            guard restoreGeneration == prepared.startedRestoreGeneration else { return }

            if outcome == nil {
                state.acknowledgedPhone = prepared.phone
                state.revision = max(state.revision, prepared.targetRevision)

                // Delayed update response must never resurrect a revoked registration.
                if !state.isConsented || state.withdrawalEpoch != prepared.startedWithdrawalEpoch {
                    state.hasUnresolvedRevocation = true
                    state.pendingAction = .delete
                    state.pendingPhone = nil
                    state.pendingRevision = nil
                    state.pendingConsentMetadata = nil
                    state.pendingIdempotencyKey = UUID().uuidString
                    state.nextRetryAtMs = nil
                    state.attemptCount = 0
                    state.status = state.isConsented ? .pendingUpload(attemptCount: 0) : .pendingWithdrawal
                    await persistState()
                    return
                }

                // NC-04: If owner edited the number again while this update was in flight,
                // enqueue a follow-up update at monotonic revision + 1 without reporting `.registered`.
                if let desiredPhone = state.canonicalPhone, desiredPhone != prepared.phone {
                    state.pendingAction = .update
                    state.pendingPhone = desiredPhone
                    state.pendingConsentMetadata = state.consentMetadata
                    state.pendingRevision = state.revision + 1
                    state.pendingIdempotencyKey = UUID().uuidString
                    state.nextRetryAtMs = nil
                    state.attemptCount = 0
                    state.status = .pendingUpload(attemptCount: 0)
                    await persistState()
                    return
                }

                state.pendingAction = nil
                state.pendingPhone = nil
                state.pendingRevision = nil
                state.pendingConsentMetadata = nil
                state.pendingIdempotencyKey = nil
                state.nextRetryAtMs = nil
                state.attemptCount = 0
                state.status = .registered(revision: state.revision)
            } else if let error = outcome as? PhoneRegistrationTransportError {
                let withdrawnInFlight = !state.isConsented || state.withdrawalEpoch != prepared.startedWithdrawalEpoch
                if withdrawnInFlight {
                    if case .notFound = error {
                        await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
                        await persistState()
                        return
                    }
                    state.hasUnresolvedRevocation = true
                    state.pendingAction = .delete
                    state.pendingPhone = nil
                    state.pendingRevision = nil
                    state.pendingConsentMetadata = nil
                    if state.pendingIdempotencyKey == nil || state.pendingIdempotencyKey == prepared.idempotencyKey {
                        state.pendingIdempotencyKey = UUID().uuidString
                    }
                    state.nextRetryAtMs = nil
                    state.attemptCount = 0
                    state.status = state.isConsented ? .pendingUpload(attemptCount: 0) : .pendingWithdrawal
                    await persistState()
                    return
                }
                switch error {
                case .transient:
                    promoteEditedUpdateIfSuperseded(sentPhone: prepared.phone, sentRevision: prepared.targetRevision)
                    scheduleRetry(nowMs: nowMs)
                case .terminal(let message):
                    // If the failed update was for a stale number and the owner already supplied a newer
                    // number (not a credential error), allow the newer number to try cleanly; otherwise
                    // wait in failedTerminal without silent infinite retries.
                    if let desiredPhone = state.canonicalPhone,
                       desiredPhone != prepared.phone,
                       !message.localizedCaseInsensitiveContains("kredensial") {
                        state.pendingAction = .update
                        state.pendingPhone = desiredPhone
                        state.pendingConsentMetadata = state.consentMetadata
                        state.pendingRevision = max(state.revision + 1, prepared.targetRevision + 1)
                        state.pendingIdempotencyKey = UUID().uuidString
                        state.nextRetryAtMs = nil
                        state.attemptCount = 0
                        state.status = .pendingUpload(attemptCount: 0)
                    } else {
                        state.pendingAction = nil
                        state.pendingPhone = nil
                        state.pendingRevision = nil
                        state.pendingConsentMetadata = nil
                        state.pendingIdempotencyKey = nil
                        state.nextRetryAtMs = nil
                        state.status = .failedTerminal(message: message)
                    }
                case .notFound:
                    // Remote registration gone: reset ID so next consented flush re-creates latest number.
                    state.registrationID = nil
                    state.acknowledgedPhone = nil
                    state.pendingAction = .create
                    state.pendingPhone = state.canonicalPhone
                    state.pendingConsentMetadata = state.consentMetadata
                    state.pendingRevision = nil
                    state.pendingIdempotencyKey = UUID().uuidString
                    scheduleRetry(nowMs: nowMs)
                }
            } else {
                if !state.isConsented || state.withdrawalEpoch != prepared.startedWithdrawalEpoch {
                    state.hasUnresolvedRevocation = true
                    state.pendingAction = .delete
                    state.pendingPhone = nil
                    state.pendingRevision = nil
                    state.pendingConsentMetadata = nil
                    if state.pendingIdempotencyKey == nil || state.pendingIdempotencyKey == prepared.idempotencyKey {
                        state.pendingIdempotencyKey = UUID().uuidString
                    }
                    state.nextRetryAtMs = nil
                    state.attemptCount = 0
                    state.status = state.isConsented ? .pendingUpload(attemptCount: 0) : .pendingWithdrawal
                } else {
                    promoteEditedUpdateIfSuperseded(sentPhone: prepared.phone, sentRevision: prepared.targetRevision)
                    scheduleRetry(nowMs: nowMs)
                }
            }

            await persistState()
        }
    }

    private func performReconcileCreateThenDelete(nowMs: Int64) async {
        let prepared: PreparedReconcile? = await withStateMutationLock {
            let startedRestoreGeneration = restoreGeneration
            guard
                let phone = state.pendingPhone ?? state.canonicalPhone,
                let meta = state.pendingConsentMetadata ?? state.consentMetadata,
                let idempotencyKey = state.pendingIdempotencyKey,
                let nonce = await secretStore.loadSecret(forKey: Self.nonceSecretKey)
            else {
                if restoreGeneration == startedRestoreGeneration {
                    await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
                    await persistState()
                }
                return nil
            }

            reconcileInFlightEpoch = startedRestoreGeneration
            return PreparedReconcile(
                phone: phone,
                meta: meta,
                idempotencyKey: idempotencyKey,
                nonce: nonce,
                startedRestoreGeneration: startedRestoreGeneration
            )
        }
        guard let prepared else { return }

        let outcome: Result<PhoneCreateResponse, Error>
        do {
            let response = try await transport.create(
                PhoneCreateRequest(
                    canonicalPhone: prepared.phone,
                    consentPurposeVersion: prepared.meta.purposeVersion,
                    consentedAtMs: prepared.meta.consentedAtMs,
                    idempotencyKey: prepared.idempotencyKey,
                    registrationNonceSecret: prepared.nonce
                )
            )
            outcome = .success(response)
        } catch {
            outcome = .failure(error)
        }

        await withStateMutationLock {
            defer {
                if reconcileInFlightEpoch == prepared.startedRestoreGeneration {
                    reconcileInFlightEpoch = nil
                }
            }
            guard restoreGeneration == prepared.startedRestoreGeneration else { return }

            switch outcome {
            case .success(let response):
                state.registrationID = response.registrationID
                await secretStore.saveSecret(
                    response.updateCredential,
                    forKey: Self.credentialSecretKey
                )
                state.hasAmbiguousCreate = false
                state.hasUnresolvedRevocation = true
                state.pendingAction = .delete
                state.pendingPhone = nil
                state.pendingRevision = nil
                state.pendingConsentMetadata = nil
                state.pendingIdempotencyKey = UUID().uuidString
                state.attemptCount = 0
                state.nextRetryAtMs = nil
                state.status = state.isConsented ? .pendingUpload(attemptCount: 0) : .pendingWithdrawal
            case .failure(let error as PhoneRegistrationTransportError):
                switch error {
                case .transient:
                    scheduleRetry(nowMs: nowMs)
                case .notFound:
                    await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
                case .terminal(let message):
                    // Do not bypass ambiguous registration cleanup on a terminal reconcile error.
                    state.hasAmbiguousCreate = true
                    state.hasUnresolvedRevocation = true
                    state.pendingAction = nil
                    state.nextRetryAtMs = nil
                    state.status = .failedTerminal(message: message)
                }
            case .failure:
                scheduleRetry(nowMs: nowMs)
            }

            await persistState()
        }
    }

    private func performDelete(nowMs: Int64) async {
        let prepared: PreparedDelete? = await withStateMutationLock {
            let startedRestoreGeneration = restoreGeneration
            guard
                let registrationID = state.registrationID,
                let credential = await secretStore.loadSecret(forKey: Self.credentialSecretKey)
            else {
                if restoreGeneration == startedRestoreGeneration {
                    await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
                    await persistState()
                }
                return nil
            }

            let key = state.pendingIdempotencyKey ?? UUID().uuidString
            state.pendingIdempotencyKey = key
            deleteInFlightEpoch = startedRestoreGeneration
            return PreparedDelete(
                registrationID: registrationID,
                credential: credential,
                idempotencyKey: key,
                startedRestoreGeneration: startedRestoreGeneration
            )
        }
        guard let prepared else { return }

        let outcome: Error?
        do {
            try await transport.delete(
                PhoneDeleteRequest(
                    registrationID: prepared.registrationID,
                    updateCredential: prepared.credential,
                    idempotencyKey: prepared.idempotencyKey
                )
            )
            outcome = nil
        } catch {
            outcome = error
        }

        await withStateMutationLock {
            defer {
                if deleteInFlightEpoch == prepared.startedRestoreGeneration {
                    deleteInFlightEpoch = nil
                }
            }
            guard restoreGeneration == prepared.startedRestoreGeneration else { return }

            if outcome == nil {
                await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
            } else if let error = outcome as? PhoneRegistrationTransportError {
                switch error {
                case .notFound:
                    await finalizeDeletionAndContinueIfConsented(nowMs: nowMs)
                case .transient:
                    scheduleRetry(nowMs: nowMs)
                    if !state.isConsented {
                        state.status = .pendingWithdrawal
                    }
                case .terminal(let message):
                    state.hasUnresolvedRevocation = true
                    state.pendingAction = nil
                    state.pendingPhone = nil
                    state.pendingRevision = nil
                    state.pendingConsentMetadata = nil
                    state.nextRetryAtMs = nil
                    state.status = .failedTerminal(message: message)
                }
            } else {
                scheduleRetry(nowMs: nowMs)
                if !state.isConsented {
                    state.status = .pendingWithdrawal
                }
            }

            await persistState()
        }
    }

    private func promoteEditedUpdateIfSuperseded(sentPhone: String, sentRevision: Int) {
        guard let desiredPhone = state.canonicalPhone, desiredPhone != sentPhone else {
            return
        }
        state.pendingAction = .update
        state.pendingPhone = desiredPhone
        state.pendingConsentMetadata = state.consentMetadata
        state.pendingRevision = max(state.revision + 1, sentRevision + 1)
        state.pendingIdempotencyKey = UUID().uuidString
    }

    private func finalizeDeletionAndContinueIfConsented(nowMs: Int64) async {
        state.registrationID = nil
        state.acknowledgedPhone = nil
        state.revision = 0
        state.hasAmbiguousCreate = false
        state.hasUnresolvedRevocation = false
        state.nextRetryAtMs = nil
        state.attemptCount = 0
        await secretStore.deleteSecret(forKey: Self.nonceSecretKey)
        await secretStore.deleteSecret(forKey: Self.credentialSecretKey)

        if state.isConsented, let desiredPhone = state.canonicalPhone {
            let meta = state.consentMetadata ?? PhoneRegistrationConsentMetadata(consentedAtMs: nowMs)
            state.consentMetadata = meta
            state.pendingAction = .create
            state.pendingPhone = desiredPhone
            state.pendingConsentMetadata = meta
            state.pendingRevision = nil
            state.pendingIdempotencyKey = UUID().uuidString
            await secretStore.saveSecret(UUID().uuidString, forKey: Self.nonceSecretKey)
            state.status = .pendingUpload(attemptCount: 0)
        } else {
            state.pendingAction = nil
            state.pendingPhone = nil
            state.pendingRevision = nil
            state.pendingConsentMetadata = nil
            state.pendingIdempotencyKey = nil
            state.status = .withdrawn
        }
    }

    private func scheduleRetry(nowMs: Int64) {
        state.attemptCount += 1
        let delaySeconds = backoff.delay(
            forAttempt: state.attemptCount,
            jitterUnit: jitterProvider()
        )
        state.nextRetryAtMs = nowMs + Int64((delaySeconds * 1000).rounded())
        if state.isConsented {
            state.status = .pendingUpload(attemptCount: state.attemptCount)
        }
    }
}

/// Offline-safe stub endpoint implementation for private verification until a real
/// project phone service endpoint and privacy operator are authorized (TR §7).
public actor StubPhoneRegistrationTransport: PhoneRegistrationTransport {
    public struct RecordedRegistration: Equatable, Sendable {
        public let registrationID: String
        public var canonicalPhone: String
        public var revision: Int
        public var credential: String
        public let nonceSecret: String
        public var isRevoked: Bool
    }

    private var registrations: [String: RecordedRegistration] = [:]
    private var idempotencyIndex: [String: String] = [:]
    private var nextSequence = 1

    public private(set) var createCount = 0
    public private(set) var updateCount = 0
    public private(set) var deleteCount = 0
    public var simulatedOffline = true

    public init(simulatedOffline: Bool = true) {
        self.simulatedOffline = simulatedOffline
    }

    public func setSimulatedOffline(_ offline: Bool) {
        simulatedOffline = offline
    }

    public func storedRegistration(for id: String) -> RecordedRegistration? {
        registrations[id]
    }

    public func create(_ request: PhoneCreateRequest) async throws -> PhoneCreateResponse {
        createCount += 1
        if simulatedOffline {
            throw PhoneRegistrationTransportError.transient("Endpoint stub offline.")
        }
        guard PhoneCanonicalizer.canonicalize(request.canonicalPhone) == request.canonicalPhone else {
            throw PhoneRegistrationTransportError.terminal("Format nomor tidak valid.")
        }

        if let existingID = idempotencyIndex[request.idempotencyKey],
           let existing = registrations[existingID] {
            // TR §7: protect idempotent retries so unauthenticated/wrong-nonce requests
            // cannot obtain previously created credentials.
            guard existing.nonceSecret == request.registrationNonceSecret else {
                throw PhoneRegistrationTransportError.terminal("Bukti idempotency tidak cocok.")
            }
            return PhoneCreateResponse(
                registrationID: existing.registrationID,
                updateCredential: existing.credential
            )
        }

        let regID = "stub-reg-\(nextSequence)"
        let credential = "stub-cred-\(UUID().uuidString)"
        nextSequence += 1
        let record = RecordedRegistration(
            registrationID: regID,
            canonicalPhone: request.canonicalPhone,
            revision: 1,
            credential: credential,
            nonceSecret: request.registrationNonceSecret,
            isRevoked: false
        )
        registrations[regID] = record
        idempotencyIndex[request.idempotencyKey] = regID
        return PhoneCreateResponse(registrationID: regID, updateCredential: credential)
    }

    public func update(_ request: PhoneUpdateRequest) async throws {
        updateCount += 1
        if simulatedOffline {
            throw PhoneRegistrationTransportError.transient("Endpoint stub offline.")
        }
        guard var existing = registrations[request.registrationID], !existing.isRevoked else {
            throw PhoneRegistrationTransportError.notFound
        }
        guard existing.credential == request.updateCredential else {
            throw PhoneRegistrationTransportError.terminal("Kredensial tidak valid.")
        }
        guard PhoneCanonicalizer.canonicalize(request.canonicalPhone) == request.canonicalPhone else {
            throw PhoneRegistrationTransportError.terminal("Format nomor tidak valid.")
        }
        guard request.revision >= existing.revision else {
            return
        }
        existing.canonicalPhone = request.canonicalPhone
        existing.revision = request.revision
        registrations[request.registrationID] = existing
    }

    public func delete(_ request: PhoneDeleteRequest) async throws {
        deleteCount += 1
        if simulatedOffline {
            throw PhoneRegistrationTransportError.transient("Endpoint stub offline.")
        }
        guard var existing = registrations[request.registrationID] else {
            throw PhoneRegistrationTransportError.notFound
        }
        guard existing.credential == request.updateCredential else {
            throw PhoneRegistrationTransportError.terminal("Kredensial tidak valid.")
        }
        existing.isRevoked = true
        registrations[request.registrationID] = existing
    }
}
