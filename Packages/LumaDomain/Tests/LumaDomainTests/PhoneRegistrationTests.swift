import XCTest
@testable import LumaDomain

final class PhoneRegistrationTests: XCTestCase {
    func testCanonicalizerFormatsIndonesianNumbersAndRejectsInvalid() {
        XCTAssertEqual(PhoneCanonicalizer.canonicalize(" 0812-0000-0123 "), "+6281200000123")
        XCTAssertEqual(PhoneCanonicalizer.canonicalize("(021) 555-0123"), "+62215550123")
        XCTAssertEqual(PhoneCanonicalizer.canonicalize("6281200000123"), "+6281200000123")
        XCTAssertEqual(PhoneCanonicalizer.canonicalize("+62 812 0000 0123"), "+6281200000123")
        XCTAssertNil(PhoneCanonicalizer.canonicalize("+0812-0000-0123"))
        XCTAssertNil(PhoneCanonicalizer.canonicalize("+021-555-0123"))
        XCTAssertNil(PhoneCanonicalizer.canonicalize("+ 081200000123"))
        XCTAssertNil(PhoneCanonicalizer.canonicalize("08+123456"))
        XCTAssertNil(PhoneCanonicalizer.canonicalize("++6281200000123"))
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

        var state = await coordinator.applyPreference(
            rawPhone: "0812-0000-0123",
            consented: false
        )
        XCTAssertFalse(state.isConsented)
        XCTAssertEqual(state.status, .localOnly)
        state = await coordinator.withdrawConsent()
        XCTAssertEqual(state.status, .localOnly)
        state = await coordinator.flushIfNeeded()

        XCTAssertFalse(state.isConsented)
        XCTAssertEqual(state.status, .localOnly)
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
        let creates = await transport.createCount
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

    func testStartupActiveAndConnectivityFlushRespectBackoffAndSingleFlight() async {
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let offlineTransport = StubPhoneRegistrationTransport(simulatedOffline: true)
        let backoff = PhoneBackoffPolicy(baseDelaySeconds: 10, maxDelaySeconds: 60, maxJitterSeconds: 0)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let firstSession = PhoneRegistrationCoordinator(
            transport: offlineTransport,
            secretStore: secrets,
            backoff: backoff,
            jitterProvider: { 0 }
        )
        let persisted = await firstSession.applyPreference(
            rawPhone: "0812-0000-0123",
            consented: true,
            now: t0
        )

        // Relaunch restores persisted snapshot while still offline -> startup flush schedules backoff.
        let delayedOnline = DelayedCreateTransport()
        let restarted = PhoneRegistrationCoordinator(
            initialState: persisted,
            transport: offlineTransport,
            secretStore: secrets,
            backoff: backoff,
            jitterProvider: { 0 }
        )
        let afterStartup = await restarted.flushIfNeeded(now: t0)
        XCTAssertEqual(afterStartup.status, .pendingUpload(attemptCount: 1))

        // App becomes active before backoff expires -> 0 extra transport attempts.
        let activeWithinBackoff = PhoneRegistrationCoordinator(
            initialState: afterStartup,
            transport: delayedOnline,
            secretStore: secrets,
            backoff: backoff,
            jitterProvider: { 0 }
        )
        let stillBackedOff = await activeWithinBackoff.flushIfNeeded(now: t0.addingTimeInterval(5))
        XCTAssertEqual(stillBackedOff.attemptCount, 1)
        let startsBeforeWindow = await delayedOnline.createStarts
        XCTAssertEqual(startsBeforeWindow, 0)

        // Connectivity returns past backoff -> single-flight allows only 1 in-flight request.
        let reconnectTime = t0.addingTimeInterval(11)
        let flushTask = Task {
            await activeWithinBackoff.flushIfNeeded(now: reconnectTime)
        }
        await delayedOnline.waitUntilCreateStarts()
        _ = await activeWithinBackoff.flushIfNeeded(now: reconnectTime)
        let startsDuringFlush = await delayedOnline.createStarts
        XCTAssertEqual(startsDuringFlush, 1)

        await delayedOnline.resumeCreate(
            with: .success(PhoneCreateResponse(registrationID: "reg-nc01", updateCredential: "cred-nc01"))
        )
        let registered = await flushTask.value
        XCTAssertEqual(registered.status, .registered(revision: 1))
    }

    func testInFlightUpdateErrorWhileWithdrawnPreservesDeleteAndNeverResurrects() async {
        let transport = DelayedUpdateErrorTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets
        )

        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true)
        var snap = await coordinator.flushIfNeeded(ignoreBackoff: true)
        XCTAssertEqual(snap.status, .registered(revision: 1))

        _ = await coordinator.applyPreference(rawPhone: "0813-0000-0456", consented: true)
        let updateFlush = Task {
            await coordinator.flushIfNeeded(ignoreBackoff: true)
        }
        await transport.waitUntilUpdateStarts()

        let duringWithdrawal = await coordinator.withdrawConsent()
        XCTAssertEqual(duringWithdrawal.status, .pendingWithdrawal)

        await transport.resumeUpdate(with: .failure(PhoneRegistrationTransportError.terminal("ditolak")))
        snap = await updateFlush.value
        XCTAssertEqual(snap.status, .withdrawn)
        XCTAssertNil(snap.registrationID)
        let deleted = await transport.deletedIDs
        XCTAssertEqual(deleted.count, 1)

        // Subsequent save with consent still off stays withdrawn without extra deletes.
        let afterSaveOff = await coordinator.applyPreference(rawPhone: "0813-0000-0456", consented: false)
        XCTAssertEqual(afterSaveOff.status, .withdrawn)
        let deletedAfter = await transport.deletedIDs
        XCTAssertEqual(deletedAfter.count, 1)
    }

    // MARK: NC-04 — edits during in-flight create/update & restart replay consistency

    func testPhoneEditDuringInFlightCreateFollowsUpAutomaticallyAndPreservesSingleFlight() async {
        let transport = NC04TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets
        )

        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true)
        let flushTask = Task {
            await coordinator.flushIfNeeded(ignoreBackoff: true)
        }
        await transport.waitUntilCreatePaused()

        // Repeated edits during in-flight create coalesce into desired state without mutating active POST.
        let firstEdit = await coordinator.applyPreference(rawPhone: "0813-0000-0456", consented: true)
        XCTAssertEqual(firstEdit.canonicalPhone, "+6281300000456")
        let secondEdit = await coordinator.applyPreference(rawPhone: "0814-0000-0789", consented: true)
        XCTAssertEqual(secondEdit.canonicalPhone, "+6281400000789")

        await transport.resumeCreateSuccess()
        let settled = await flushTask.value

        XCTAssertEqual(settled.status, .registered(revision: 2))
        XCTAssertEqual(settled.canonicalPhone, "+6281400000789")
        XCTAssertEqual(settled.acknowledgedPhone, "+6281400000789")
        XCTAssertNil(settled.pendingAction)

        let maxConcurrent = await transport.maxConcurrentRequests
        let createdPhones = await transport.createdPhones
        let updates = await transport.updates
        let serverPhone = await transport.serverPhone
        let serverRevision = await transport.serverRevision
        XCTAssertEqual(maxConcurrent, 1, "at most one active request may run at any time")
        XCTAssertEqual(createdPhones, ["+6281200000123"])
        XCTAssertEqual(updates.map(\.canonicalPhone), ["+6281400000789"])
        XCTAssertEqual(updates.map(\.revision), [2])
        XCTAssertEqual(serverPhone, "+6281400000789")
        XCTAssertEqual(serverRevision, 2)
    }

    func testPhoneEditDuringAmbiguousCreateReplaysOldPayloadAcrossRestartThenUpdates() async {
        let transport = NC04TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let recorder = SnapshotRecorder()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let firstCoordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            backoff: PhoneBackoffPolicy(baseDelaySeconds: 10, maxDelaySeconds: 10, maxJitterSeconds: 0),
            jitterProvider: { 0 },
            persistSnapshot: { snap in await recorder.record(snap) }
        )

        _ = await firstCoordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true, now: t0)
        let firstFlush = Task {
            await firstCoordinator.flushIfNeeded(now: t0, ignoreBackoff: true)
        }
        await transport.waitUntilCreatePaused()

        // Edit phone while create is in-flight, then simulate ambiguous create timeout.
        _ = await firstCoordinator.applyPreference(rawPhone: "0813-0000-0456", consented: true, now: t0)
        await transport.resumeCreateAmbiguousTimeout()
        let persistedAfterTimeout = await firstFlush.value

        XCTAssertTrue(persistedAfterTimeout.hasAmbiguousCreate)
        XCTAssertEqual(persistedAfterTimeout.pendingAction, .create)
        XCTAssertEqual(persistedAfterTimeout.pendingPhone, "+6281200000123")
        XCTAssertEqual(persistedAfterTimeout.canonicalPhone, "+6281300000456")

        // App restarts from persisted JSON snapshot + Keychain nonce.
        await transport.setPauseNextCreate(false)
        let restarted = PhoneRegistrationCoordinator(
            initialState: persistedAfterTimeout,
            transport: transport,
            secretStore: secrets,
            backoff: PhoneBackoffPolicy(baseDelaySeconds: 10, maxDelaySeconds: 10, maxJitterSeconds: 0),
            jitterProvider: { 0 }
        )
        let final = await restarted.flushIfNeeded(now: t0.addingTimeInterval(15))

        XCTAssertEqual(final.status, .registered(revision: 2))
        XCTAssertEqual(final.acknowledgedPhone, "+6281300000456")
        XCTAssertNil(final.pendingAction)

        let createPayloads = await transport.createRequests
        let updatePayloads = await transport.updates
        let lastRecorded = await recorder.lastSnapshot
        XCTAssertEqual(createPayloads.count, 2)
        XCTAssertEqual(createPayloads[0].canonicalPhone, "+6281200000123")
        XCTAssertEqual(createPayloads[1].canonicalPhone, "+6281200000123", "replay must repeat original payload")
        XCTAssertEqual(createPayloads[0].idempotencyKey, createPayloads[1].idempotencyKey)
        XCTAssertEqual(createPayloads[0].registrationNonceSecret, createPayloads[1].registrationNonceSecret)
        XCTAssertEqual(updatePayloads.map(\.canonicalPhone), ["+6281300000456"])
        XCTAssertEqual(updatePayloads.map(\.revision), [2])
        XCTAssertEqual(lastRecorded?.canonicalPhone, "+6281300000456")
    }

    func testPhoneEditDuringInFlightUpdateSuccessAndFailureFollowUpWithoutReSaving() async {
        let transport = NC04TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            backoff: PhoneBackoffPolicy(baseDelaySeconds: 10, maxDelaySeconds: 10, maxJitterSeconds: 0),
            jitterProvider: { 0 }
        )

        await transport.setPauseNextCreate(false)
        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true, now: t0)
        var snap = await coordinator.flushIfNeeded(now: t0, ignoreBackoff: true)
        XCTAssertEqual(snap.status, .registered(revision: 1))

        // Part A: Update rev 2 succeeds while repeated edits (0814 -> 0815) land in-flight.
        await transport.setPauseNextUpdate(true)
        _ = await coordinator.applyPreference(rawPhone: "0813-0000-0456", consented: true, now: t0.addingTimeInterval(1))
        let updateFlush = Task {
            await coordinator.flushIfNeeded(now: t0.addingTimeInterval(1), ignoreBackoff: true)
        }
        await transport.waitUntilUpdatePaused()

        _ = await coordinator.applyPreference(rawPhone: "0814-0000-0789", consented: true, now: t0.addingTimeInterval(2))
        let duringUpdate = await coordinator.applyPreference(rawPhone: "0815-0000-0999", consented: true, now: t0.addingTimeInterval(3))
        XCTAssertEqual(duringUpdate.status, .pendingUpload(attemptCount: 0))

        await transport.resumeUpdateSuccess()
        snap = await updateFlush.value

        XCTAssertEqual(snap.status, .registered(revision: 3))
        XCTAssertEqual(snap.acknowledgedPhone, "+6281500000999")
        XCTAssertNil(snap.pendingAction)
        var updates = await transport.updates
        XCTAssertEqual(updates.map(\.revision), [2, 3])
        XCTAssertEqual(updates.map(\.canonicalPhone), ["+6281300000456", "+6281500000999"])

        // Part B: Update rev 4 fails transiently while edit 0817 arrives -> promoted rev 5 sends cleanly after backoff.
        await transport.setPauseNextUpdate(true)
        _ = await coordinator.applyPreference(rawPhone: "0816-0000-0111", consented: true, now: t0.addingTimeInterval(4))
        let failingUpdateFlush = Task {
            await coordinator.flushIfNeeded(now: t0.addingTimeInterval(4), ignoreBackoff: true)
        }
        await transport.waitUntilUpdatePaused()

        _ = await coordinator.applyPreference(rawPhone: "0817-0000-0222", consented: true, now: t0.addingTimeInterval(5))
        await transport.resumeUpdateFailure(.transient("koneksi putus"))
        snap = await failingUpdateFlush.value

        XCTAssertEqual(snap.status, .pendingUpload(attemptCount: 1))
        XCTAssertEqual(snap.pendingAction, .update)
        XCTAssertEqual(snap.pendingPhone, "+6281700000222")
        XCTAssertEqual(snap.pendingRevision, 5)
        XCTAssertNotNil(snap.nextRetryAtMs)

        // Backoff expires -> sends rev 5 with latest edited number automatically.
        snap = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(20))
        XCTAssertEqual(snap.status, .registered(revision: 5))
        XCTAssertEqual(snap.acknowledgedPhone, "+6281700000222")
        let serverPhone = await transport.serverPhone
        let serverRevision = await transport.serverRevision
        XCTAssertEqual(serverPhone, "+6281700000222")
        XCTAssertEqual(serverRevision, 5)
        updates = await transport.updates
        XCTAssertEqual(updates.map(\.revision), [2, 3, 4, 5])
    }

    // MARK: NC-05 — plain save on pending DELETE keeps key, retry schedule, and attempt count

    func testPlainSaveOnPendingDeletePreservesIdempotencyKeyAttemptCountAndBackoff() async {
        let transport = NC04TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            backoff: PhoneBackoffPolicy(baseDelaySeconds: 60, maxDelaySeconds: 60, maxJitterSeconds: 0),
            jitterProvider: { 0 }
        )

        await transport.setPauseNextCreate(false)
        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true, now: t0)
        var snap = await coordinator.flushIfNeeded(now: t0, ignoreBackoff: true)
        XCTAssertEqual(snap.status, .registered(revision: 1))

        await transport.setDeleteError(.transient("offline"))
        snap = await coordinator.withdrawConsent(now: t0.addingTimeInterval(1))
        let originalDeleteKey = snap.pendingIdempotencyKey
        let originalWithdrawalEpoch = snap.withdrawalEpoch
        XCTAssertNotNil(originalDeleteKey)

        snap = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(2), ignoreBackoff: true)
        XCTAssertEqual(snap.status, .pendingWithdrawal)
        XCTAssertEqual(snap.pendingAction, .delete)
        XCTAssertEqual(snap.attemptCount, 1)
        let expectedRetryAtMs = snap.nextRetryAtMs
        XCTAssertNotNil(expectedRetryAtMs)
        let deletesAfterFirstAttempt = await transport.deletes
        XCTAssertEqual(deletesAfterFirstAttempt.count, 1)

        // Plain shop-name save in D22 while consent toggle remains off (and even with phone cleared).
        let resavedSamePhone = await coordinator.applyPreference(
            rawPhone: "0812-0000-0123",
            consented: false,
            now: t0.addingTimeInterval(10)
        )
        XCTAssertEqual(resavedSamePhone.pendingAction, .delete)
        XCTAssertEqual(resavedSamePhone.pendingIdempotencyKey, originalDeleteKey)
        XCTAssertEqual(resavedSamePhone.nextRetryAtMs, expectedRetryAtMs)
        XCTAssertEqual(resavedSamePhone.attemptCount, 1)
        XCTAssertEqual(resavedSamePhone.withdrawalEpoch, originalWithdrawalEpoch)

        let resavedClearedPhone = await coordinator.applyPreference(
            rawPhone: nil,
            consented: false,
            now: t0.addingTimeInterval(15)
        )
        XCTAssertEqual(resavedClearedPhone.pendingIdempotencyKey, originalDeleteKey)
        XCTAssertEqual(resavedClearedPhone.nextRetryAtMs, expectedRetryAtMs)
        XCTAssertEqual(resavedClearedPhone.attemptCount, 1)

        // Even when online again, flush inside the backoff window does nothing.
        await transport.setDeleteError(nil)
        let insideBackoff = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(30))
        XCTAssertEqual(insideBackoff.status, .pendingWithdrawal)
        var deletesNow = await transport.deletes
        XCTAssertEqual(deletesNow.count, 1)

        // Past backoff window, DELETE completes with the preserved idempotency key.
        let pastBackoff = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(70))
        XCTAssertEqual(pastBackoff.status, .withdrawn)
        XCTAssertNil(pastBackoff.registrationID)
        deletesNow = await transport.deletes
        XCTAssertEqual(deletesNow.count, 2)
        XCTAssertEqual(deletesNow.map(\.idempotencyKey), [originalDeleteKey!, originalDeleteKey!])
    }

    func testReConsentDuringPendingReconcileReconcilesAndDeletesOldRowBeforeCreatingNewAcrossRestart() async throws {
        let transport = NC06TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let backoff = PhoneBackoffPolicy(baseDelaySeconds: 30, maxDelaySeconds: 60, maxJitterSeconds: 0)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            backoff: backoff,
            jitterProvider: { 0 }
        )

        let initial = await coordinator.applyPreference(
            rawPhone: "0812-0000-0123",
            consented: true,
            now: t0
        )
        let originalMeta = initial.consentMetadata
        let flushTask = Task {
            await coordinator.flushIfNeeded(now: t0, ignoreBackoff: true)
        }
        await transport.waitUntilCreatePaused()

        // Owner withdraws while POST for row A is in flight, then transport times out ambiguously.
        _ = await coordinator.withdrawConsent(now: t0.addingTimeInterval(1))
        await transport.resumeCreateAmbiguousTimeout()
        let pending = await flushTask.value

        XCTAssertEqual(pending.pendingAction, .reconcileCreateThenDelete)
        XCTAssertTrue(pending.hasAmbiguousCreate)
        XCTAssertTrue(pending.hasUnresolvedRevocation)
        XCTAssertEqual(pending.attemptCount, 1)
        let originalKey = try XCTUnwrap(pending.pendingIdempotencyKey)
        let loadedOriginalNonce = await secrets.loadSecret(forKey: PhoneRegistrationCoordinator.nonceSecretKey)
        let originalNonce = try XCTUnwrap(loadedOriginalNonce)
        let originalRetryAtMs = try XCTUnwrap(pending.nextRetryAtMs)
        var serverRows = await transport.activeRegistrations
        XCTAssertEqual(serverRows, ["reg-1": "+6281200000123"])

        // Owner turns consent back on (and edits phone twice) BEFORE reconciliation runs.
        let reconsented = await coordinator.applyPreference(
            rawPhone: "0813-0000-0456",
            consented: true,
            now: t0.addingTimeInterval(5)
        )
        let editedWhileWaiting = await coordinator.applyPreference(
            rawPhone: "0814-0000-0789",
            consented: true,
            now: t0.addingTimeInterval(6)
        )
        XCTAssertTrue(editedWhileWaiting.isConsented)
        XCTAssertEqual(editedWhileWaiting.canonicalPhone, "+6281400000789")
        XCTAssertEqual(editedWhileWaiting.pendingAction, .reconcileCreateThenDelete)
        XCTAssertEqual(editedWhileWaiting.pendingPhone, "+6281200000123")
        XCTAssertEqual(editedWhileWaiting.pendingConsentMetadata, originalMeta)
        XCTAssertEqual(editedWhileWaiting.pendingIdempotencyKey, originalKey)
        XCTAssertEqual(editedWhileWaiting.attemptCount, 1)
        XCTAssertEqual(editedWhileWaiting.nextRetryAtMs, originalRetryAtMs)
        XCTAssertEqual(editedWhileWaiting.status, .pendingUpload(attemptCount: 1))
        let nonceDuringWait = await secrets.loadSecret(forKey: PhoneRegistrationCoordinator.nonceSecretKey)
        XCTAssertEqual(nonceDuringWait, originalNonce)

        // Simulate process restart via snapshot serialization while inside backoff window.
        let encoded = try JSONEncoder().encode(editedWhileWaiting)
        let decoded = try JSONDecoder().decode(PhoneRegistrationStateSnapshot.self, from: encoded)
        await transport.setPauseNextCreate(false)
        let restarted = PhoneRegistrationCoordinator(
            initialState: decoded,
            transport: transport,
            secretStore: secrets,
            backoff: backoff,
            jitterProvider: { 0 }
        )

        // Flush inside backoff does not bypass wait.
        let blockedByBackoff = await restarted.flushIfNeeded(now: t0.addingTimeInterval(15))
        XCTAssertEqual(blockedByBackoff.pendingAction, .reconcileCreateThenDelete)
        let createsInsideBackoff = await transport.createRequests
        XCTAssertEqual(createsInsideBackoff.count, 1)

        // After backoff expires, coordinator reconciles reg-1 with K1/N1, deletes reg-1,
        // and only then creates fresh reg-2 for +6281400000789 with new key/nonce.
        let settled = await restarted.flushIfNeeded(now: t0.addingTimeInterval(40))
        XCTAssertEqual(settled.status, .registered(revision: 1))
        XCTAssertEqual(settled.registrationID, "reg-2")
        XCTAssertEqual(settled.acknowledgedPhone, "+6281400000789")
        XCTAssertFalse(settled.hasUnresolvedRevocation)
        XCTAssertFalse(settled.hasAmbiguousCreate)

        let creates = await transport.createRequests
        let deletes = await transport.deletes
        let events = await transport.events
        let maxConcurrent = await transport.maxConcurrentRequests
        serverRows = await transport.activeRegistrations

        XCTAssertEqual(creates.count, 3)
        XCTAssertEqual(creates[1].canonicalPhone, "+6281200000123")
        XCTAssertEqual(creates[1].consentedAtMs, originalMeta?.consentedAtMs)
        XCTAssertEqual(creates[1].idempotencyKey, originalKey)
        XCTAssertEqual(creates[1].registrationNonceSecret, originalNonce)

        XCTAssertEqual(deletes.map(\.registrationID), ["reg-1"])

        XCTAssertEqual(creates[2].canonicalPhone, "+6281400000789")
        XCTAssertNotEqual(creates[2].idempotencyKey, originalKey)
        XCTAssertNotEqual(creates[2].registrationNonceSecret, originalNonce)
        XCTAssertEqual(events, ["create(+6281200000123)", "create(+6281200000123)", "delete(reg-1)", "create(+6281400000789)"])
        XCTAssertEqual(serverRows, ["reg-2": "+6281400000789"])
        XCTAssertEqual(maxConcurrent, 1)
        _ = reconsented
    }

    func testWithdrawAndEditDuringPendingDeleteAfterReconcileOrPendingDeleteReConsent() async throws {
        // Subcase A: transient failure on DELETE after reconcile + re-consent, then edit and re-withdraw.
        let transport = NC06TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let backoff = PhoneBackoffPolicy(baseDelaySeconds: 20, maxDelaySeconds: 60, maxJitterSeconds: 0)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            backoff: backoff,
            jitterProvider: { 0 }
        )

        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true, now: t0)
        let flush1 = Task { await coordinator.flushIfNeeded(now: t0, ignoreBackoff: true) }
        await transport.waitUntilCreatePaused()
        _ = await coordinator.withdrawConsent(now: t0.addingTimeInterval(1))
        await transport.resumeCreateAmbiguousTimeout()
        _ = await flush1.value

        _ = await coordinator.applyPreference(rawPhone: "0813-0000-0456", consented: true, now: t0.addingTimeInterval(2))
        await transport.setPauseNextCreate(false)
        await transport.setDeleteError(.transient("offline saat delete"))

        let afterDeleteFail = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(25))
        XCTAssertEqual(afterDeleteFail.pendingAction, .delete)
        XCTAssertEqual(afterDeleteFail.registrationID, "reg-1")
        XCTAssertEqual(afterDeleteFail.status, .pendingUpload(attemptCount: 1))
        let deleteKey = try XCTUnwrap(afterDeleteFail.pendingIdempotencyKey)
        let deleteRetryAtMs = try XCTUnwrap(afterDeleteFail.nextRetryAtMs)
        var createsNow = await transport.createRequests
        XCTAssertEqual(createsNow.count, 2, "must not create B before DELETE completes")

        // Edit while DELETE is backing off must preserve .delete and backoff.
        let editedDuringDelete = await coordinator.applyPreference(
            rawPhone: "0815-0000-0999",
            consented: true,
            now: t0.addingTimeInterval(27)
        )
        XCTAssertEqual(editedDuringDelete.pendingAction, .delete)
        XCTAssertEqual(editedDuringDelete.pendingIdempotencyKey, deleteKey)
        XCTAssertEqual(editedDuringDelete.nextRetryAtMs, deleteRetryAtMs)
        XCTAssertEqual(editedDuringDelete.attemptCount, 1)

        // Owner withdraws again while waiting: preserves DELETE key & backoff and stops registration B.
        let withdrawnWhileWaiting = await coordinator.withdrawConsent(now: t0.addingTimeInterval(28))
        XCTAssertFalse(withdrawnWhileWaiting.isConsented)
        XCTAssertEqual(withdrawnWhileWaiting.status, .pendingWithdrawal)
        XCTAssertEqual(withdrawnWhileWaiting.pendingAction, .delete)
        XCTAssertEqual(withdrawnWhileWaiting.pendingIdempotencyKey, deleteKey)
        XCTAssertEqual(withdrawnWhileWaiting.nextRetryAtMs, deleteRetryAtMs)
        XCTAssertEqual(withdrawnWhileWaiting.attemptCount, 1)

        await transport.setDeleteError(nil)
        let settled = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(60))
        XCTAssertEqual(settled.status, .withdrawn)
        XCTAssertNil(settled.registrationID)
        XCTAssertFalse(settled.hasUnresolvedRevocation)
        createsNow = await transport.createRequests
        XCTAssertEqual(createsNow.count, 2, "re-withdrawing cancels creation of B")
        let remainingRows = await transport.activeRegistrations
        XCTAssertTrue(remainingRows.isEmpty)

        // Subcase B: Re-consent during pending DELETE (after withdrawing registered reg) finishes DELETE first.
        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true, now: t0.addingTimeInterval(70))
        var subB = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(70), ignoreBackoff: true)
        XCTAssertEqual(subB.registrationID, "reg-2")
        await transport.setDeleteError(.transient("offline"))
        _ = await coordinator.withdrawConsent(now: t0.addingTimeInterval(71))
        subB = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(72), ignoreBackoff: true)
        XCTAssertEqual(subB.pendingAction, .delete)
        let subBDeleteKey = try XCTUnwrap(subB.pendingIdempotencyKey)
        let subBRetryAtMs = try XCTUnwrap(subB.nextRetryAtMs)

        let reconsentedSubB = await coordinator.applyPreference(
            rawPhone: "0816-0000-0111",
            consented: true,
            now: t0.addingTimeInterval(75)
        )
        XCTAssertEqual(reconsentedSubB.pendingAction, .delete)
        XCTAssertEqual(reconsentedSubB.pendingIdempotencyKey, subBDeleteKey)
        XCTAssertEqual(reconsentedSubB.nextRetryAtMs, subBRetryAtMs)
        XCTAssertEqual(reconsentedSubB.attemptCount, 1)
        XCTAssertEqual(reconsentedSubB.status, .pendingUpload(attemptCount: 1))

        await transport.setDeleteError(nil)
        let settledSubB = await coordinator.flushIfNeeded(now: t0.addingTimeInterval(120))
        XCTAssertEqual(settledSubB.status, .registered(revision: 1))
        XCTAssertEqual(settledSubB.registrationID, "reg-3")
        XCTAssertEqual(settledSubB.acknowledgedPhone, "+6281600000111")
        let rowsSubB = await transport.activeRegistrations
        XCTAssertEqual(rowsSubB, ["reg-3": "+6281600000111"])
    }

    func testTerminalErrorsDuringReconcileOrDeleteNeverBypassDeletion() async {
        // Reconcile terminal error stops without creating B and subsequent save still reconciles A first.
        let transport = NC06TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(transport: transport, secretStore: secrets)

        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true)
        let flushTask = Task { await coordinator.flushIfNeeded(ignoreBackoff: true) }
        await transport.waitUntilCreatePaused()
        _ = await coordinator.withdrawConsent()
        await transport.resumeCreateAmbiguousTimeout()
        _ = await flushTask.value

        _ = await coordinator.applyPreference(rawPhone: "0813-0000-0456", consented: true)
        await transport.setPauseNextCreate(false)
        await transport.setNextReconcileCreateError(.terminal("reconcile ditolak"))

        let reconcileTerminal = await coordinator.flushIfNeeded(ignoreBackoff: true)
        XCTAssertEqual(reconcileTerminal.status, .failedTerminal(message: "reconcile ditolak"))
        XCTAssertNil(reconcileTerminal.pendingAction)
        XCTAssertTrue(reconcileTerminal.hasUnresolvedRevocation)
        var rows = await transport.activeRegistrations
        XCTAssertEqual(rows, ["reg-1": "+6281200000123"], "row B must not be created after terminal reconcile failure")

        // Saving again re-queues reconcile (not create B), and when DELETE fails terminally it still blocks B.
        let retryAfterReconcileTerminal = await coordinator.applyPreference(rawPhone: "0814-0000-0789", consented: true)
        XCTAssertEqual(retryAfterReconcileTerminal.pendingAction, .reconcileCreateThenDelete)
        await transport.setDeleteError(.terminal("hapus ditolak"))

        let deleteTerminal = await coordinator.flushIfNeeded(ignoreBackoff: true)
        XCTAssertEqual(deleteTerminal.status, .failedTerminal(message: "hapus ditolak"))
        XCTAssertEqual(deleteTerminal.registrationID, "reg-1")
        XCTAssertTrue(deleteTerminal.hasUnresolvedRevocation)
        rows = await transport.activeRegistrations
        XCTAssertEqual(rows, ["reg-1": "+6281200000123"], "row B must not be created and row A must not be updated after terminal DELETE failure")

        // Saving again re-queues DELETE A (not PUT A / POST B); once DELETE succeeds, reg-2 is created.
        let retryAfterDeleteTerminal = await coordinator.applyPreference(rawPhone: "0814-0000-0789", consented: true)
        XCTAssertEqual(retryAfterDeleteTerminal.pendingAction, .delete)
        await transport.setDeleteError(nil)

        let settled = await coordinator.flushIfNeeded(ignoreBackoff: true)
        XCTAssertEqual(settled.status, .registered(revision: 1))
        XCTAssertEqual(settled.registrationID, "reg-2")
        rows = await transport.activeRegistrations
        XCTAssertEqual(rows, ["reg-2": "+6281400000789"])
    }

    func testRestoreDuringPendingReconcileAfterReConsentResetsAndLegacyReconcileSnapshotHonorsNC06() async throws {
        let transport = NC06TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let coordinator = PhoneRegistrationCoordinator(transport: transport, secretStore: secrets)

        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true)
        let flushTask = Task { await coordinator.flushIfNeeded(ignoreBackoff: true) }
        await transport.waitUntilCreatePaused()
        _ = await coordinator.withdrawConsent()
        await transport.resumeCreateAmbiguousTimeout()
        _ = await flushTask.value

        _ = await coordinator.applyPreference(rawPhone: "0813-0000-0456", consented: true)
        await coordinator.resetForBackupRestore()
        let reset = await coordinator.currentSnapshot()
        XCTAssertFalse(reset.isConsented)
        XCTAssertFalse(reset.hasUnresolvedRevocation)
        XCTAssertNil(reset.pendingAction)
        XCTAssertEqual(reset.status, .localOnly)
        let nonceAfterRestore = await secrets.loadSecret(forKey: PhoneRegistrationCoordinator.nonceSecretKey)
        XCTAssertNil(nonceAfterRestore)

        // Legacy 2c6078c snapshot JSON (no `hasUnresolvedRevocation` key) with `.reconcileCreateThenDelete`
        // and re-consent decodes cleanly with `hasUnresolvedRevocation == true`.
        let legacyJSON = """
        {
          "isConsented": false,
          "canonicalPhone": "+6281200000123",
          "registrationID": null,
          "revision": 0,
          "pendingAction": "reconcileCreateThenDelete",
          "pendingIdempotencyKey": "legacy-k1",
          "attemptCount": 0,
          "withdrawalEpoch": 1,
          "hasAmbiguousCreate": true,
          "status": { "pendingWithdrawal": {} }
        }
        """
        let decoded = try JSONDecoder().decode(
            PhoneRegistrationStateSnapshot.self,
            from: Data(legacyJSON.utf8)
        )
        XCTAssertTrue(decoded.hasUnresolvedRevocation)
    }

    func testConcurrentConsentAndWithdrawPersistMatchesFinalActorStateAndNeverResurrects() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phone-persist-race-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tracker = PersistWriteTracker()
        let slowDelay = SlowOnceSecretStore()

        // First: prove delayed earlier persist cannot overwrite later withdrawal on disk.
        let fileURL = dir.appendingPathComponent("state-delayed.json")
        let transport = StubPhoneRegistrationTransport(simulatedOffline: false)
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: slowDelay,
            persistSnapshot: { snapshot in
                let seq = tracker.recordEnter()
                if seq == 1 {
                    // Yield so a later task has every chance to race ahead if unserialized.
                    try? await Task.sleep(nanoseconds: 30_000_000)
                }
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: fileURL, options: .atomic)
                }
                tracker.recordExit()
            }
        )

        async let consentTask = coordinator.applyPreference(rawPhone: "0812-0000-0123", consented: true)
        await Task.yield()
        async let withdrawTask = coordinator.withdrawConsent()
        _ = await (consentTask, withdrawTask)

        XCTAssertEqual(tracker.peakActive(), 1, "persistSnapshot must never run concurrently")
        let actorAfterDelayed = await coordinator.currentSnapshot()
        let diskData = try Data(contentsOf: fileURL)
        let reopenedAfterDelayed = try JSONDecoder().decode(PhoneRegistrationStateSnapshot.self, from: diskData)
        XCTAssertEqual(reopenedAfterDelayed, actorAfterDelayed)
        XCTAssertFalse(reopenedAfterDelayed.isConsented, "withdrawn state must not resurrect on disk")
        XCTAssertEqual(reopenedAfterDelayed.status, .withdrawn)

        // Second: multi-round stress matching concurrent applyPreference / withdrawConsent / flushIfNeeded.
        for round in 0..<40 {
            let roundURL = dir.appendingPathComponent("state-\(round).json")
            tracker.reset()
            let roundTransport = StubPhoneRegistrationTransport(simulatedOffline: round % 2 == 0)
            let roundSecrets = SlowOnceSecretStore()
            let c = PhoneRegistrationCoordinator(
                transport: roundTransport,
                secretStore: roundSecrets,
                persistSnapshot: { snapshot in
                    let order = tracker.recordEnter()
                    if order == 1 {
                        await Task.yield()
                    }
                    if let data = try? JSONEncoder().encode(snapshot) {
                        try? data.write(to: roundURL, options: .atomic)
                    }
                    tracker.recordExit()
                }
            )
            _ = await c.applyPreference(rawPhone: "0899-0000-\(String(format: "%04d", round))", consented: true)
            async let p1 = c.applyPreference(rawPhone: "0811-0000-\(String(format: "%04d", round))", consented: true)
            async let f1 = c.flushIfNeeded(ignoreBackoff: true)
            await Task.yield()
            async let w1 = c.withdrawConsent()
            _ = await (p1, f1, w1)

            XCTAssertEqual(tracker.peakActive(), 1, "overlapping persist in round \(round)")
            let finalActor = await c.currentSnapshot()
            let reopened = try JSONDecoder().decode(
                PhoneRegistrationStateSnapshot.self,
                from: Data(contentsOf: roundURL)
            )
            XCTAssertEqual(reopened, finalActor, "round \(round) file drifted from actor state")
            if !finalActor.isConsented {
                XCTAssertFalse(reopened.isConsented, "round \(round) consent resurrected on disk after withdraw")
            }
        }
    }

    func testFlushCompletionDoesNotOverwriteNewerSameRevisionPreferenceOrWithdrawalOnDisk() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phone-flush-race-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("state-flush.json")
        let transport = NC06TrackingTransport()
        let secrets = InMemoryPhoneRegistrationSecretStore()
        let tracker = PersistWriteTracker()
        let coordinator = PhoneRegistrationCoordinator(
            transport: transport,
            secretStore: secrets,
            persistSnapshot: { snapshot in
                _ = tracker.recordEnter()
                await Task.yield()
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: fileURL, options: .atomic)
                }
                tracker.recordExit()
            }
        )

        // Start consented upload; pause while network create is in flight, then withdraw on same number.
        _ = await coordinator.applyPreference(rawPhone: "0812-0000-0999", consented: true)
        await transport.setDeleteError(.transient("offline"))
        let flushTask = Task { await coordinator.flushIfNeeded(ignoreBackoff: true) }
        await transport.waitUntilCreatePaused()

        _ = await coordinator.withdrawConsent()
        await transport.resumeCreateSuccess()
        _ = await flushTask.value

        XCTAssertEqual(tracker.peakActive(), 1)
        let finalActor = await coordinator.currentSnapshot()
        let reopened = try JSONDecoder().decode(
            PhoneRegistrationStateSnapshot.self,
            from: Data(contentsOf: fileURL)
        )
        XCTAssertEqual(reopened, finalActor)
        XCTAssertFalse(reopened.isConsented)
        XCTAssertEqual(reopened.pendingAction, .delete)
        XCTAssertEqual(reopened.status, .pendingWithdrawal)
    }
}

private final class PersistWriteTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private var maxActive = 0
    private var count = 0

    func recordEnter() -> Int {
        lock.lock()
        defer { lock.unlock() }
        active += 1
        maxActive = max(maxActive, active)
        count += 1
        return count
    }

    func recordExit() {
        lock.lock()
        defer { lock.unlock() }
        active -= 1
    }

    func peakActive() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return maxActive
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        active = 0
        maxActive = 0
        count = 0
    }
}

private actor SlowOnceSecretStore: PhoneRegistrationSecretStore {
    private var storage: [String: String] = [:]
    private var yieldedOnce = false

    func saveSecret(_ value: String, forKey key: String) async {
        if !yieldedOnce {
            yieldedOnce = true
            await Task.yield()
        }
        storage[key] = value
    }

    func loadSecret(forKey key: String) async -> String? {
        storage[key]
    }

    func deleteSecret(forKey key: String) async {
        await Task.yield()
        storage.removeValue(forKey: key)
    }
}

private actor NC06TrackingTransport: PhoneRegistrationTransport {
    private var pauseNextCreate = true
    private var createContinuation: CheckedContinuation<PhoneCreateResponse, Error>?
    private var createPausedWaiter: CheckedContinuation<Void, Never>?
    private var deleteError: PhoneRegistrationTransportError?
    private var nextReconcileCreateError: PhoneRegistrationTransportError?

    private var activeRequests = 0
    private(set) var maxConcurrentRequests = 0
    private var nextSequence = 1
    private(set) var createRequests: [PhoneCreateRequest] = []
    private(set) var updates: [PhoneUpdateRequest] = []
    private(set) var deletes: [PhoneDeleteRequest] = []
    private(set) var events: [String] = []
    private(set) var activeRegistrations: [String: String] = [:]
    private var idempotencyMap: [String: (id: String, cred: String, nonce: String, phone: String)] = [:]

    func setPauseNextCreate(_ pause: Bool) { pauseNextCreate = pause }
    func setDeleteError(_ error: PhoneRegistrationTransportError?) { deleteError = error }
    func setNextReconcileCreateError(_ error: PhoneRegistrationTransportError?) { nextReconcileCreateError = error }

    func waitUntilCreatePaused() async {
        if createContinuation != nil { return }
        await withCheckedContinuation { createPausedWaiter = $0 }
    }

    func resumeCreateAmbiguousTimeout() {
        let req = createRequests.last!
        let regID = "reg-\(nextSequence)"
        let cred = "cred-\(nextSequence)"
        nextSequence += 1
        idempotencyMap[req.idempotencyKey] = (id: regID, cred: cred, nonce: req.registrationNonceSecret, phone: req.canonicalPhone)
        activeRegistrations[regID] = req.canonicalPhone
        createContinuation?.resume(throwing: PhoneRegistrationTransportError.transient("timeout ambigu"))
        createContinuation = nil
    }

    func resumeCreateSuccess() {
        let req = createRequests.last!
        let regID = "reg-\(nextSequence)"
        let cred = "cred-\(nextSequence)"
        nextSequence += 1
        idempotencyMap[req.idempotencyKey] = (id: regID, cred: cred, nonce: req.registrationNonceSecret, phone: req.canonicalPhone)
        activeRegistrations[regID] = req.canonicalPhone
        createContinuation?.resume(returning: PhoneCreateResponse(registrationID: regID, updateCredential: cred))
        createContinuation = nil
    }

    func create(_ request: PhoneCreateRequest) async throws -> PhoneCreateResponse {
        activeRequests += 1
        maxConcurrentRequests = max(maxConcurrentRequests, activeRequests)
        defer { activeRequests -= 1 }

        createRequests.append(request)
        events.append("create(\(request.canonicalPhone))")

        if pauseNextCreate {
            createPausedWaiter?.resume()
            createPausedWaiter = nil
            return try await withCheckedThrowingContinuation { cont in
                createContinuation = cont
            }
        }

        if let err = nextReconcileCreateError {
            nextReconcileCreateError = nil
            throw err
        }

        if let existing = idempotencyMap[request.idempotencyKey] {
            guard existing.nonce == request.registrationNonceSecret else {
                throw PhoneRegistrationTransportError.terminal("nonce mismatch")
            }
            return PhoneCreateResponse(registrationID: existing.id, updateCredential: existing.cred)
        }

        let regID = "reg-\(nextSequence)"
        let cred = "cred-\(nextSequence)"
        nextSequence += 1
        idempotencyMap[request.idempotencyKey] = (id: regID, cred: cred, nonce: request.registrationNonceSecret, phone: request.canonicalPhone)
        activeRegistrations[regID] = request.canonicalPhone
        return PhoneCreateResponse(registrationID: regID, updateCredential: cred)
    }

    func update(_ request: PhoneUpdateRequest) async throws {
        activeRequests += 1
        maxConcurrentRequests = max(maxConcurrentRequests, activeRequests)
        defer { activeRequests -= 1 }

        updates.append(request)
        events.append("update(\(request.registrationID),\(request.canonicalPhone))")
        if activeRegistrations[request.registrationID] != nil {
            activeRegistrations[request.registrationID] = request.canonicalPhone
        } else {
            throw PhoneRegistrationTransportError.notFound
        }
    }

    func delete(_ request: PhoneDeleteRequest) async throws {
        activeRequests += 1
        maxConcurrentRequests = max(maxConcurrentRequests, activeRequests)
        defer { activeRequests -= 1 }

        deletes.append(request)
        events.append("delete(\(request.registrationID))")
        if let deleteError {
            throw deleteError
        }
        activeRegistrations.removeValue(forKey: request.registrationID)
    }
}

private actor NC04TrackingTransport: PhoneRegistrationTransport {
    private var pauseNextCreate = true
    private var pauseNextUpdate = false
    private var createContinuation: CheckedContinuation<PhoneCreateResponse, Error>?
    private var createPausedWaiter: CheckedContinuation<Void, Never>?
    private var updateContinuation: CheckedContinuation<Void, Error>?
    private var updatePausedWaiter: CheckedContinuation<Void, Never>?
    private var deleteError: PhoneRegistrationTransportError?

    private var activeRequests = 0
    private(set) var maxConcurrentRequests = 0
    private(set) var createRequests: [PhoneCreateRequest] = []
    private(set) var createdPhones: [String] = []
    private(set) var updates: [PhoneUpdateRequest] = []
    private(set) var deletes: [PhoneDeleteRequest] = []
    private(set) var serverPhone: String?
    private(set) var serverRevision = 0
    private var idempotencyMap: [String: (id: String, cred: String, nonce: String, phone: String)] = [:]

    func setPauseNextCreate(_ pause: Bool) { pauseNextCreate = pause }
    func setPauseNextUpdate(_ pause: Bool) { pauseNextUpdate = pause }
    func setDeleteError(_ error: PhoneRegistrationTransportError?) { deleteError = error }

    func waitUntilCreatePaused() async {
        if createContinuation != nil { return }
        await withCheckedContinuation { createPausedWaiter = $0 }
    }

    func waitUntilUpdatePaused() async {
        if updateContinuation != nil { return }
        await withCheckedContinuation { updatePausedWaiter = $0 }
    }

    func resumeCreateSuccess() {
        let req = createRequests.last!
        let record = (id: "reg-nc04", cred: "cred-nc04", nonce: req.registrationNonceSecret, phone: req.canonicalPhone)
        idempotencyMap[req.idempotencyKey] = record
        createdPhones.append(req.canonicalPhone)
        serverPhone = req.canonicalPhone
        serverRevision = 1
        createContinuation?.resume(returning: PhoneCreateResponse(registrationID: record.id, updateCredential: record.cred))
        createContinuation = nil
    }

    func resumeCreateAmbiguousTimeout() {
        // Server recorded the create despite client timing out!
        let req = createRequests.last!
        idempotencyMap[req.idempotencyKey] = (id: "reg-nc04", cred: "cred-nc04", nonce: req.registrationNonceSecret, phone: req.canonicalPhone)
        serverPhone = req.canonicalPhone
        serverRevision = 1
        createContinuation?.resume(throwing: PhoneRegistrationTransportError.transient("timeout ambigu"))
        createContinuation = nil
    }

    func resumeUpdateSuccess() {
        let req = updates.last!
        serverPhone = req.canonicalPhone
        serverRevision = req.revision
        updateContinuation?.resume()
        updateContinuation = nil
    }

    func resumeUpdateFailure(_ error: PhoneRegistrationTransportError) {
        updateContinuation?.resume(throwing: error)
        updateContinuation = nil
    }

    func create(_ request: PhoneCreateRequest) async throws -> PhoneCreateResponse {
        activeRequests += 1
        maxConcurrentRequests = max(maxConcurrentRequests, activeRequests)
        defer { activeRequests -= 1 }

        createRequests.append(request)
        if pauseNextCreate {
            createPausedWaiter?.resume()
            createPausedWaiter = nil
            return try await withCheckedThrowingContinuation { cont in
                createContinuation = cont
            }
        }
        if let existing = idempotencyMap[request.idempotencyKey] {
            guard existing.nonce == request.registrationNonceSecret else {
                throw PhoneRegistrationTransportError.terminal("nonce mismatch")
            }
            return PhoneCreateResponse(registrationID: existing.id, updateCredential: existing.cred)
        }
        let record = (id: "reg-nc04", cred: "cred-nc04", nonce: request.registrationNonceSecret, phone: request.canonicalPhone)
        idempotencyMap[request.idempotencyKey] = record
        createdPhones.append(request.canonicalPhone)
        serverPhone = request.canonicalPhone
        serverRevision = 1
        return PhoneCreateResponse(registrationID: record.id, updateCredential: record.cred)
    }

    func update(_ request: PhoneUpdateRequest) async throws {
        activeRequests += 1
        maxConcurrentRequests = max(maxConcurrentRequests, activeRequests)
        defer { activeRequests -= 1 }

        updates.append(request)
        if pauseNextUpdate {
            pauseNextUpdate = false
            updatePausedWaiter?.resume()
            updatePausedWaiter = nil
            return try await withCheckedThrowingContinuation { cont in
                updateContinuation = cont
            }
        }
        serverPhone = request.canonicalPhone
        serverRevision = request.revision
    }

    func delete(_ request: PhoneDeleteRequest) async throws {
        activeRequests += 1
        maxConcurrentRequests = max(maxConcurrentRequests, activeRequests)
        defer { activeRequests -= 1 }

        deletes.append(request)
        if let deleteError {
            throw deleteError
        }
        serverPhone = nil
    }
}

private actor SnapshotRecorder {
    private var snapshots: [PhoneRegistrationStateSnapshot] = []
    var lastSnapshot: PhoneRegistrationStateSnapshot? { snapshots.last }
    func record(_ snapshot: PhoneRegistrationStateSnapshot) {
        snapshots.append(snapshot)
    }
}

private actor DelayedUpdateErrorTransport: PhoneRegistrationTransport {
    private var updateContinuation: CheckedContinuation<Void, Error>?
    private var updateStartedWaiter: CheckedContinuation<Void, Never>?
    private var updateStarted = false
    private(set) var deletedIDs: [String] = []

    func waitUntilUpdateStarts() async {
        if updateStarted { return }
        await withCheckedContinuation { cont in
            updateStartedWaiter = cont
        }
    }

    func resumeUpdate(with result: Result<Void, Error>) {
        switch result {
        case .success:
            updateContinuation?.resume()
        case .failure(let error):
            updateContinuation?.resume(throwing: error)
        }
        updateContinuation = nil
    }

    func create(_ request: PhoneCreateRequest) async throws -> PhoneCreateResponse {
        PhoneCreateResponse(registrationID: "reg-upd", updateCredential: "cred-upd")
    }

    func update(_ request: PhoneUpdateRequest) async throws {
        updateStarted = true
        updateStartedWaiter?.resume()
        updateStartedWaiter = nil
        try await withCheckedThrowingContinuation { cont in
            updateContinuation = cont
        }
    }

    func delete(_ request: PhoneDeleteRequest) async throws {
        deletedIDs.append(request.registrationID)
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
