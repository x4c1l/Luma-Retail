import XCTest
@testable import LumaStore

final class ConcurrencyTests: XCTestCase {
    func testConcurrentDraftWritesAreSerializedByTheStore() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        let attempts = 64
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<attempts {
                group.addTask {
                    let draft = OnboardingDraft(
                        step: index.isMultiple(of: 2) ? .shopProfile : .initialSettings,
                        shopName: "Warung \(index)",
                        phone: nil,
                        phoneConsent: false,
                        ppnEnabled: false,
                        ppnRateBasisPoints: nil,
                        updatedAt: fixtureDate
                    )
                    try await store.saveOnboardingDraft(draft)
                }
            }
            try await group.waitForAll()
        }

        let loaded = try await store.loadOnboardingDraft()
        let unwrapped = try XCTUnwrap(loaded)
        XCTAssertTrue(unwrapped.shopName.hasPrefix("Warung "))

        let connection = try database.rawConnection()
        defer { connection.close() }
        let rowCount = try connection.scalarInt("SELECT count(*) FROM onboarding_draft")
        XCTAssertEqual(rowCount, 1)
        await store.close()
    }

    func testConcurrentReadsAndWritesDoNotFail() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        let shop = try makeShop(name: "Warung Bu Sari")

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    if index.isMultiple(of: 4) {
                        _ = try await store.loadShop()
                        _ = try await store.hasCompletedSetup()
                    } else {
                        try await store.saveOnboardingDraft(
                            OnboardingDraft(
                                step: .shopProfile,
                                shopName: "Warung \(index)",
                                updatedAt: fixtureDate
                            )
                        )
                    }
                }
            }
            try await group.waitForAll()
        }

        try await store.saveShop(shop)
        let loaded = try await store.loadShop()
        let unwrapped = try XCTUnwrap(loaded)
        XCTAssertEqual(unwrapped.id, shop.id)
        let completed = try await store.hasCompletedSetup()
        XCTAssertTrue(completed)
        await store.close()
    }

    func testConcurrentRenamesKeepOneShopRow() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        let shop = try makeShop(name: "Warung Awal")
        try await store.saveShop(shop)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<32 {
                group.addTask {
                    var renamed = shop
                    renamed.name = "Warung \(index)"
                    renamed.updatedAt = fixtureDate
                    try await store.saveShop(renamed)
                }
            }
            try await group.waitForAll()
        }

        let loaded = try await store.loadShop()
        let unwrapped = try XCTUnwrap(loaded)
        XCTAssertEqual(unwrapped.id, shop.id)
        XCTAssertTrue(unwrapped.name.hasPrefix("Warung "))
        await store.close()
    }
}
