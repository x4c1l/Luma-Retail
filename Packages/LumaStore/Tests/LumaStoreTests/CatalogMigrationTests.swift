import XCTest
import LumaDomain
@testable import LumaStore

final class CatalogMigrationTests: XCTestCase {
    /// Builds a database that only has schema version 1, the way a device that
    /// installed LR-1.4 would look.
    private func makeVersionOneDatabase() throws -> TestDatabase {
        let database = try makeTestDatabase()
        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)
        try Migration.migrate(connection, upTo: 1)
        return database
    }

    func testUpgradeFromVersionOneKeepsTheShop() async throws {
        let database = try makeVersionOneDatabase()

        let connection = try database.rawConnection()
        try connection.execute(
            """
            INSERT INTO shop (id, name, currency_code, time_zone, created_at_ms, updated_at_ms)
            VALUES ('\(UUID().uuidString)', 'Warung Bu Sari', 'IDR', 'Asia/Jakarta', 1, 1)
            """
        )
        let versionBefore = try connection.scalarInt("PRAGMA user_version")
        connection.close()
        XCTAssertEqual(versionBefore, 1)

        let store = try database.open()
        let version = try await store.currentSchemaVersion()
        XCTAssertEqual(version, Migration.latestVersion)

        let shop = try await store.loadShop()
        XCTAssertEqual(shop?.name, "Warung Bu Sari")

        let product = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 25_000,
                barcode: "001234"
            )
        )
        XCTAssertEqual(product.balance, .zero)
        await store.close()
    }

    func testVersionTwoCreatesTheCatalogTables() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        let names = try connection.scalarText(
            """
            SELECT group_concat(name, ',') FROM (
                SELECT name FROM sqlite_master
                WHERE type = 'table'
                  AND name IN ('product', 'product_unit', 'barcode',
                               'stock_movement', 'stock_balance')
                ORDER BY name
            )
            """
        )
        XCTAssertEqual(names, "barcode,product,product_unit,stock_balance,stock_movement")
    }
}

private extension Migration {
    /// Applies migrations up to and including `version`, used to reproduce an
    /// older device schema in tests.
    static func migrate(_ connection: SQLiteConnection, upTo version: Int32) throws {
        let recorded = try connection.scalarInt("PRAGMA user_version")
        for migration in all where migration.version <= version && Int64(migration.version) > recorded {
            try connection.withWriteTransaction {
                try connection.execute(migration.sql)
                try connection.execute("PRAGMA user_version = \(migration.version)")
            }
        }
    }
}
