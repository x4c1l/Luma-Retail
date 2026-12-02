import XCTest
@testable import LumaDomain

final class PhoneRegistrationTests: XCTestCase {
    func testCanonicalizerFormatsIndonesianNumbersAndRejectsInvalid() {
        XCTAssertEqual(PhoneCanonicalizer.canonicalize(" 0812-0000-0123 "), "+6281200000123")
        XCTAssertEqual(PhoneCanonicalizer.canonicalize("6281200000123"), "+6281200000123")
        XCTAssertEqual(PhoneCanonicalizer.canonicalize("+62 812 0000 0123"), "+6281200000123")
        XCTAssertNil(PhoneCanonicalizer.canonicalize(nil))
        XCTAssertNil(PhoneCanonicalizer.canonicalize("   "))
        XCTAssertNil(PhoneCanonicalizer.canonicalize("123"))
        XCTAssertNil(PhoneCanonicalizer.canonicalize("0812abc0123"))
    }

    func testOptOutKeepsPhoneLocalOnlyWithZeroTransportCalls() async {
        let transport = StubPhoneRegistrationTransport(simulatedOffline: false)
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets
        )

        let state = await coordinator.applyPreference(
            rawPhone: "0812-0000-0123",
            consented: false
        )
        _ = await coordinator.flushIfNeeded()

        XCTAssertFalse(state.isConsented)
        XCTAssertEqual(state.status, .withdrawn)
        XCTAssertNil(state.pendingAction)
        let creates = await transport.createCount
        let updates = await transport.updateCount
        let deletes = await transport.deleteCount
        XCTAssertEqual(creates + updates + deletes, 0)
    }

    func testOfflineQueueTransientBackoffAndSuccessfulCreateUpdateAndWithdraw() async {
        let transport = StubPhoneRegistrationTransport(simulatedOffline: true)
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            backoff: PhoneBackoffPolicy(baseDelaySeconds: 10, maxDelaySeconds: 60, maxJitterSeconds: 2),
            jitterProvider: { 0.5 }
        )

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var snapshot = await coordinator.applyPreference(
            rawPhone: "0812-0000-0123",
            consented: true,
            now: t0
        )
        XCTAssertEqual(snapshot.status, .pendingUpload(attemptCount: 0))

        // Flush while offline records transient retry with backoff (10s + 1s = 11s).
        snapshot = await coordinator.flushIfNeeded(now: t0)
        XCTAssertEqual(snapshot.status, .pendingUpload(attemptCount: 1))
        XCTAssertEqual(
            snapshot.nextRetryAtMs,
            Int64(t0.timeIntervalSince1970 * 1000) + 11_000
        )

        // Calling inside backoff window does not hit transport again.
        snapshot = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(5))
        var creates = await transport.createCount
        XCTAssertEqual(creates, 1)

        // Go online and advance past backoff window -> registers revision 1.
        await transport.setSimulatedOffline(false)
        let t1 = t0.addingTimeInterval(12)
        snapshot = await coordinator.flushIfNeeded(now: t1)
        XCTAssertEqual(snapshot.status, .registered(revision: 1))
        let regID = snapshot.registrationID
        XCTAssertNotNil(regID)
        let stored = await transport.storedRegistration(for: regID!)
        XCTAssertEqual(stored?.canonicalPhone, "+6281200000123")
        XCTAssertEqual(stored?.isRevoked, false)

        // Owner updates synthetic phone number -> PUT revision 2.
        snapshot = await coordinator.applyPreference(
            rawPhone: "0813-0000-0456",
            consented: true,
            now: t1.addingTimeInterval(1)
        )
        XCTAssertEqual(snapshot.pendingAction, .update)
        snapshot = await coordinator.flushIfNeeded(now: t1.addingTimeInterval(2))
        XCTAssertEqual(snapshot.status, .registered(revision: 2))
        let updated = await transport.storedRegistration(for: regID!)
        XCTAssertEqual(updated?.canonicalPhone, "+6281300000456")
        XCTAssertEqual(updated?.revision, 2)

        // Local withdrawal queues DELETE and cleans credentials upon completion.
        snapshot = await coordinator.withdrawConsent(now: t1.addingTimeInterval(3))
        XCTAssertEqual(snapshot.status, .pendingWithdrawal)
        snapshot = await coordinator.flushIfNeeded(now: t1.addingTimeInterval(4))
        XCTAssertEqual(snapshot.status, .withdrawn)
        XCTAssertNil(snapshot.registrationID)
        let revoked = await transport.storedRegistration(for: regID!)
        XCTAssertEqual(revoked?.isRevoked, true)
        let credAfterDelete = await secrets.loadSecret(forKey: PhoneRegistrationCoordinator.credentialSecretKey)
        XCTAssertNil(credAfterDelete)
    }

    func testUnauthenticatedIdempotentReplayDoesNotLeakCredential() async throws {
        let transport = StubPhoneRegistrationTransport(simulatedOffline: false)
        let first = try await transport.create(
            PhoneCreateRequest(
                canonicalPhone: "+6281200000123",
                consentPurposeVersion: PhoneRegistrationConsentMetadata.currentPurposeVersion,
                consentedAtMs: 1_700_000_000_000,
                idempotencyKey: "idem-1",
                registrationNonceSecret: "nonce-secret-A"
            )
        )

        do {
            _ = try await transport.create(
                PhoneCreateRequest(
                    canonicalPhone: "+6281200000123",
                    consentPurposeVersion: PhoneRegistrationConsentMetadata.currentPurposeVersion,
                    consentedAtMs: 1_700_000_000_000,
                    idempotencyKey: "idem-1",
                    registrationNonceSecret: "wrong-nonce"
                )
            )
            XCTFail("expected terminal error when replay nonce does not match")
        } catch let error as PhoneRegistrationTransportError {
            guard case .terminal = error else {
                return XCTFail("expected terminal rejection")
            }
        }

        let validRetry = try await transport.create(
            PhoneCreateRequest(
                canonicalPhone: "+6281200000123",
                consentPurposeVersion: PhoneRegistrationConsentMetadata.currentPurposeVersion,
                consentedAtMs: 1_700_000_000_000,
                idempotencyKey: "idem-1",
                registrationNonceSecret: "nonce-secret-A"
            )
        )
        XCTAssertEqual(validRetry, first)
    }

    func testDelayedCreateCannotResurrectWithdrawnRegistrationAndSingleFlightDeduplicatesCallbacks() async {
        let delayedTransport = DelayedCreateTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(
            transport: delayedTransport,
            secretStore: secrets
        )

        _ = await coordinator.applyPreference(
            rawPhone: "0812-0000-0123",
            consented: true
        )

        let firstFlush = Task {
            await coordinator.flushIfNeeded(ignoreBackoff: true)
        }
        await delayedTransport.waitUntilCreateStarts()

        // Duplicate connectivity callback while flushing must send no second create.
        _ = await coordinator.flushIfNeeded(ignoreBackoff: true)
        let createAttempts = await delayedTransport.createStarts
        XCTAssertEqual(createAttempts, 1)

        // Owner withdraws consent while POST is still in flight!
        let duringWithdrawal = await coordinator.withdrawConsent()
        XCTAssertEqual(duringWithdrawal.status, .pendingWithdrawal)

        // Delayed POST response arrives now -> coordinator must revoke immediately,
        // never resurrect `.registered`.
        await delayedTransport.resumeCreate(
            with: .success(PhoneCreateResponse(registrationID: "reg-late", updateCredential: "cred-late"))
        )
        let finalSnapshot = await firstFlush.value
        XCTAssertEqual(finalSnapshot.status, .withdrawn)
        XCTAssertNil(finalSnapshot.registrationID)
        let deletedIDs = await delayedTransport.deletedIDs
        XCTAssertEqual(deletedIDs, ["reg-late"])
    }

    func testAmbiguousCreateReconcilesThenDeletesBeforeDiscardingAndRestoreResets() async {
        let transport = AmbiguousCreateTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            backoff: PhoneBackoffPolicy(baseDelaySeconds: 1, maxDelaySeconds: 1, maxJitterSeconds: 0)
        )

        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true)
        // First flush fails transiently after server already recorded create (ambiguous create).
        var snap = await coordinator.flushIfNeeded(ignoreBackoff: true)
        XCTAssertTrue(snap.hasAmbiguousCreate)

        // Withdraw locally: coordinator keeps reconcileCreateThenDelete queued!
        snap = await coordinator.withdrawConsent()
        XCTAssertEqual(snap.pendingAction, .reconcileCreateThenDelete)
        XCTAssertEqual(snap.status, .pendingWithdrawal)

        // Next flush reconciles using original nonce/key, recovers credential, and deletes.
        await transport.setRecoverable(true)
        snap = await coordinator.flushIfNeeded(ignoreBackoff: true)
        XCTAssertEqual(snap.status, .withdrawn)
        let deleted = await transport.deletedIDs
        XCTAssertEqual(deleted, ["reg-ambiguous"])

        // Re-grant then verify resetForBackupRestore clears everything cleanly.
        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true)
        await coordinator.resetForBackupRestore()
        let reset = await coordinator.currentSnapshot()
        XCTAssertFalse(reset.isConsented)
        XCTAssertEqual(reset.status, .localOnly)
        XCTAssertNil(reset.pendingAction)
    }
}

private actor DelayedCreateTransport: PhoneRegistrationTransport {
    private var continuation: CheckedContinuation<PhoneCreateResponse, Error>?
    private var startedWaiter: CheckedContinuation<Void, Never>?
    private(set) var createStarts = 0
    private(set) var deletedIDs: [String] = []

    func waitUntilCreateStarts() async {
        if createStarts > 0 { return }
        await withCheckedContinuation { cont in
            startedWaiter = cont
        }
    }

    func resumeCreate(with result: Result<PhoneCreateResponse, Error>) {
        switch result {
        case .success(let value):
            continuation?.resume(returning: value)
        case .failure(let error):
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func create(_ request: PhoneCreateRequest) async throws -> PhoneCreateResponse {
        createStarts += 1
        startedWaiter?.resume()
        startedWaiter = nil
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
        }
    }

    func update(_ request: PhoneUpdateRequest) async throws {}

    func delete(_ request: PhoneDeleteRequest) async throws {
        deletedIDs.append(request.registrationID)
    }
}

private actor AmbiguousCreateTransport: PhoneRegistrationTransport {
    private var recoverable = false
    private var savedKey: String?
    private var savedNonce: String?
    private(set) var deletedIDs: [String] = []

    func setRecoverable(_ value: Bool) {
        recoverable = value
    }

    func create(_ request: PhoneCreateRequest) async throws -> PhoneCreateResponse {
        if !recoverable {
            savedKey = request.idempotencyKey
            savedNonce = request.registrationNonceSecret
            throw PhoneRegistrationTransportError.transient("Timeout setelah kirim")
        }
        guard request.idempotencyKey == savedKey,
              request.registrationNonceSecret == savedNonce else {
            throw PhoneRegistrationTransportError.terminal("Identitas tidak cocok")
        }
        return PhoneCreateResponse(registrationID: "reg-ambiguous", updateCredential: "cred-ambiguous")
    }

    func update(_ request: PhoneUpdateRequest) async throws {}

    func delete(_ request: PhoneDeleteRequest) async throws {
        deletedIDs.append(request.registrationID)
    }
}
