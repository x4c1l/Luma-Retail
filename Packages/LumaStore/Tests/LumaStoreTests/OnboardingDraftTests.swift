import XCTest
@testable import LumaStore

final class OnboardingDraftTests: XCTestCase {
    func testDraftSurvivesCloseAndReopen() async throws {
        let database = try makeTestDatabase()
        let first = try database.open()

        let draft = OnboardingDraft(
            step: .initialSettings,
            shopName: "Warung Bu Sari",
            phone: "0812-3456-7890",
            phoneConsent: true,
            ppnEnabled: true,
            ppnRateBasisPoints: 1_100,
            updatedAt: fixtureDate
        )
        try await first.saveOnboardingDraft(draft)
        await first.close()

        let reopened = try database.open()
        let loaded = try await reopened.loadOnboardingDraft()
        XCTAssertEqual(loaded, draft)
        await reopened.close()
    }

    func testDraftCanBeReplacedAndCleared() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        try await store.saveOnboardingDraft(
            OnboardingDraft(step: .shopProfile, shopName: "Warung", updatedAt: fixtureDate)
        )
        try await store.saveOnboardingDraft(
            OnboardingDraft(
                step: .initialSettings,
                shopName: "Warung Bu Sari",
                phone: nil,
                phoneConsent: false,
                ppnEnabled: false,
                ppnRateBasisPoints: nil,
                updatedAt: fixtureDate
            )
        )

        let loaded = try await store.loadOnboardingDraft()
        let unwrapped = try XCTUnwrap(loaded)
        XCTAssertEqual(unwrapped.step, .initialSettings)
        XCTAssertEqual(unwrapped.shopName, "Warung Bu Sari")

        try await store.clearOnboardingDraft()
        let cleared = try await store.loadOnboardingDraft()
        XCTAssertNil(cleared)
        await store.close()
    }

    func testDraftKeepsOneRow() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        for index in 0..<5 {
            try await store.saveOnboardingDraft(
                OnboardingDraft(step: .shopProfile, shopName: "Warung \(index)", updatedAt: fixtureDate)
            )
        }
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        let rowCount = try connection.scalarInt("SELECT count(*) FROM onboarding_draft")
        XCTAssertEqual(rowCount, 1)
    }

    func testDraftWithNullOptionalFieldsRoundTrips() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        let draft = OnboardingDraft(
            step: .shopProfile,
            shopName: "",
            phone: nil,
            phoneConsent: false,
            ppnEnabled: false,
            ppnRateBasisPoints: nil,
            updatedAt: fixtureDate
        )
        try await store.saveOnboardingDraft(draft)
        await store.close()

        let reopened = try database.open()
        let loaded = try await reopened.loadOnboardingDraft()
        XCTAssertEqual(loaded, draft)
        await reopened.close()
    }

    func testDraftRateOutsideRangeIsRejected() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        do {
            try await store.saveOnboardingDraft(
                OnboardingDraft(step: .initialSettings, ppnEnabled: true, ppnRateBasisPoints: 12_000)
            )
            XCTFail("rate above 100 percent must be rejected")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        await store.close()
    }

    func testCompletedSetupLeavesDraftUntilCleared() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveOnboardingDraft(
            OnboardingDraft(step: .initialSettings, shopName: "Warung", updatedAt: fixtureDate)
        )
        try await store.saveShop(makeShop())

        let beforeClear = try await store.loadOnboardingDraft()
        XCTAssertNotNil(beforeClear)

        try await store.clearOnboardingDraft()
        let afterClear = try await store.loadOnboardingDraft()
        XCTAssertNil(afterClear)
        await store.close()
    }

    func testDefaultsLeavePhoneConsentAndPPNOff() {
        let draft = OnboardingDraft(step: .shopProfile)
        XCTAssertNil(draft.phone)
        XCTAssertFalse(draft.phoneConsent)
        XCTAssertFalse(draft.ppnEnabled)
        XCTAssertNil(draft.ppnRateBasisPoints)
    }

    func testStoreNameAloneCompletesOfflineAndEnforcesSingleShop() async throws {
        let database = try makeTestDatabase()
        let first = try database.open()

        // Interrupted during D03 with only store name entered.
        try await first.saveOnboardingDraft(
            OnboardingDraft(step: .initialSettings, shopName: "Warung Sintetis", updatedAt: fixtureDate)
        )
        await first.close()

        // Relaunch resumes draft at initialSettings, then finishes setup with name alone.
        let resumed = try database.open()
        let rawDraft = try await resumed.loadOnboardingDraft()
        let loadedDraft = try XCTUnwrap(rawDraft)
        XCTAssertEqual(loadedDraft.step, .initialSettings)
        XCTAssertEqual(loadedDraft.shopName, "Warung Sintetis")
        XCTAssertFalse(loadedDraft.phoneConsent)
        XCTAssertFalse(loadedDraft.ppnEnabled)

        let shop = try Shop(
            name: loadedDraft.shopName,
            phone: loadedDraft.phone,
            timeZoneIdentifier: "Asia/Jakarta",
            ppnEnabled: loadedDraft.ppnEnabled,
            ppnRateBasisPoints: loadedDraft.ppnRateBasisPoints ?? 0
        )
        try await resumed.saveShop(shop)
        try await resumed.clearOnboardingDraft()
        await resumed.close()

        // Next launch skips onboarding straight to configured shop and rejects second shop.
        let readySession = try database.open()
        let completed = try await readySession.hasCompletedSetup()
        XCTAssertTrue(completed)
        let rawShop = try await readySession.loadShop()
        let persistedShop = try XCTUnwrap(rawShop)
        XCTAssertEqual(persistedShop.name, "Warung Sintetis")
        XCTAssertEqual(persistedShop.currencyCode, "IDR")
        XCTAssertNil(persistedShop.phone)
        XCTAssertFalse(persistedShop.ppnEnabled)
        let remainingDraft = try await readySession.loadOnboardingDraft()
        XCTAssertNil(remainingDraft)

        do {
            try await readySession.saveShop(try makeShop(name: "Toko Kedua"))
            XCTFail("Expected second shop to be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .shopAlreadyExists)
        }
        await readySession.close()
    }
}
