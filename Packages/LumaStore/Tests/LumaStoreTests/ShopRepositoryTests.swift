import CSQLite
import XCTest
@testable import LumaStore

final class ShopRepositoryTests: XCTestCase {
    func testSavesAndLoadsShop() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        let shop = try Shop(
            name: "  Warung Bu Sari ",
            phone: " 0812-3456-7890 ",
            timeZoneIdentifier: "Asia/Jakarta",
            ppnEnabled: true,
            ppnRateBasisPoints: 1_100,
            receiptHeader: " Terima kasih ",
            receiptFooter: "",
            createdAt: fixtureDate,
            updatedAt: fixtureDate
        )
        try await store.saveShop(shop)

        let loaded = try await store.loadShop()
        let unwrapped = try XCTUnwrap(loaded)
        XCTAssertEqual(unwrapped.id, shop.id)
        XCTAssertEqual(unwrapped.name, "Warung Bu Sari")
        XCTAssertEqual(unwrapped.phone, "0812-3456-7890")
        XCTAssertEqual(unwrapped.currencyCode, "IDR")
        XCTAssertEqual(unwrapped.timeZoneIdentifier, "Asia/Jakarta")
        XCTAssertTrue(unwrapped.ppnEnabled)
        XCTAssertEqual(unwrapped.ppnRateBasisPoints, 1_100)
        XCTAssertEqual(unwrapped.receiptHeader, "Terima kasih")
        XCTAssertNil(unwrapped.receiptFooter)
        XCTAssertEqual(unwrapped.createdAt, fixtureDate)
        XCTAssertEqual(unwrapped.updatedAt, fixtureDate)
        XCTAssertEqual(unwrapped.timeZone.identifier, "Asia/Jakarta")
        await store.close()
    }

    func testHasCompletedSetupTracksTheShopRow() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        let completedBefore = try await store.hasCompletedSetup()
        let shopBefore = try await store.loadShop()
        XCTAssertFalse(completedBefore)
        XCTAssertNil(shopBefore)

        try await store.saveShop(makeShop())
        let completedAfter = try await store.hasCompletedSetup()
        XCTAssertTrue(completedAfter)
        await store.close()
    }

    func testSecondShopIsRejectedByTheRepository() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        try await store.saveShop(makeShop(name: "Warung Bu Sari"))
        let other = try makeShop(name: "Warung Lain")

        do {
            try await store.saveShop(other)
            XCTFail("a second shop must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .shopAlreadyExists)
        }

        let loaded = try await store.loadShop()
        let unwrapped = try XCTUnwrap(loaded)
        XCTAssertEqual(unwrapped.name, "Warung Bu Sari")
        await store.close()
    }

    func testSchemaRejectsASecondShopRow() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)

        XCTAssertThrowsError(
            try connection.execute(
                """
                INSERT INTO shop (id, name, currency_code, time_zone, created_at_ms, updated_at_ms)
                VALUES ('\(UUID().uuidString)', 'Warung Kedua', 'IDR', 'Asia/Jakarta', 0, 0)
                """
            )
        ) { error in
            guard case StoreError.sqlite(let code, _) = error else {
                return XCTFail("expected a sqlite error, got \(error)")
            }
            XCTAssertEqual(code & 0xFF, Int32(SQLITE_CONSTRAINT))
        }
    }

    func testRenamingTheShopUpdatesTheSameRow() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        let original = try makeShop(name: "Warung Bu Sari")
        try await store.saveShop(original)

        var renamed = original
        renamed.name = "Warung Bu Sari Jaya"
        renamed.phone = nil
        renamed.updatedAt = fixtureDate
        try await store.saveShop(renamed)

        let loaded = try await store.loadShop()
        let unwrapped = try XCTUnwrap(loaded)
        XCTAssertEqual(unwrapped.id, original.id)
        XCTAssertEqual(unwrapped.name, "Warung Bu Sari Jaya")
        XCTAssertNil(unwrapped.phone)
        await store.close()
    }

    func testEmptyNameIsRejected() {
        XCTAssertThrowsError(try Shop(name: "   ")) { error in
            XCTAssertEqual(
                error as? StoreError,
                .invalidValue("Nama toko wajib diisi.")
            )
        }
    }

    func testPhoneIsOptionalAndNormalized() throws {
        XCTAssertNil(try ShopFieldValidator.normalizedPhone(nil))
        XCTAssertNil(try ShopFieldValidator.normalizedPhone("   "))
        XCTAssertEqual(
            try ShopFieldValidator.normalizedPhone(" 0812 3456 7890 "),
            "0812 3456 7890"
        )
        XCTAssertThrowsError(try ShopFieldValidator.normalizedPhone("0812abc"))
        XCTAssertThrowsError(try ShopFieldValidator.normalizedPhone("123"))
    }

    func testInvalidTimeZoneIsRejected() {
        XCTAssertThrowsError(try Shop(name: "Warung", timeZoneIdentifier: "Mars/Olympus"))
    }

    func testPPNRateRangeIsValidated() {
        XCTAssertNoThrow(try Shop(name: "Warung", ppnEnabled: true, ppnRateBasisPoints: 10_000))
        XCTAssertThrowsError(try Shop(name: "Warung", ppnEnabled: true, ppnRateBasisPoints: 10_001))
        XCTAssertThrowsError(try Shop(name: "Warung", ppnEnabled: true, ppnRateBasisPoints: -1))
    }

    func testDisabledPPNStoresZeroRate() throws {
        let shop = try Shop(name: "Warung", ppnEnabled: false, ppnRateBasisPoints: 1_100)
        XCTAssertFalse(shop.ppnEnabled)
        XCTAssertEqual(shop.ppnRateBasisPoints, 0)
    }

    func testCurrencyIsIDROnly() {
        XCTAssertThrowsError(try Shop(name: "Warung", currencyCode: "USD"))
    }
}
