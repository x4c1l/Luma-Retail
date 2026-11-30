import XCTest
import LumaDomain
@testable import LumaStore

/// LR-2.1 acceptance criterion 6, promoted from the QA scratch copy: with
/// extended result codes enabled, a UNIQUE constraint surfaces as 2067, which
/// is why the store compares `code & 0xFF`.
final class ExtendedResultCodeTests: XCTestCase {
    func testSecondShopRowReportsExtendedConstraintCode() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }

        let statement = try connection.prepare(
            """
            INSERT INTO shop (id, singleton, name, currency_code, time_zone,
                              created_at_ms, updated_at_ms)
            VALUES (?, 1, 'Warung Kedua', 'IDR', 'Asia/Jakarta', 1, 1)
            """
        )
        try statement.bindText(UUID().uuidString, at: 1)

        do {
            try statement.run()
            XCTFail("a second shop row must be rejected by the schema")
        } catch let StoreError.sqlite(code, _) {
            XCTAssertEqual(code, 2067, "extended code must be SQLITE_CONSTRAINT_UNIQUE")
            XCTAssertEqual(code & 0xFF, 19, "masked code must be SQLITE_CONSTRAINT")
        }
    }
}
