import CSQLite
import XCTest
@testable import LumaStore

final class MigrationTests: XCTestCase {
    func testMigratesEmptyDatabaseAndRecordsSchemaVersion() throws {
        let database = try makeTestDatabase()
        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)

        let emptyVersion = try connection.scalarInt("PRAGMA user_version")
        XCTAssertEqual(emptyVersion, 0)

        try Migration.migrate(connection)

        let migratedVersion = try connection.scalarInt("PRAGMA user_version")
        XCTAssertEqual(migratedVersion, Int64(Migration.latestVersion))
        let tableCount = try connection.scalarInt(tableCountSQL)
        XCTAssertEqual(tableCount, 2)
    }

    func testMigrationIsIdempotentOnReopen() async throws {
        let database = try makeTestDatabase()

        let first = try database.open()
        let firstVersion = try await first.currentSchemaVersion()
        await first.close()

        let second = try database.open()
        let secondVersion = try await second.currentSchemaVersion()
        await second.close()

        XCTAssertEqual(firstVersion, Migration.latestVersion)
        XCTAssertEqual(secondVersion, firstVersion)

        let connection = try database.rawConnection()
        defer { connection.close() }
        let tableCount = try connection.scalarInt(tableCountSQL)
        XCTAssertEqual(tableCount, 2)
    }

    func testOpenConfiguresJournalForeignKeysAndDurability() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)

        let journalMode = try connection.scalarText("PRAGMA journal_mode")
        XCTAssertEqual(journalMode, "wal")
        let foreignKeys = try connection.scalarInt("PRAGMA foreign_keys")
        XCTAssertEqual(foreignKeys, 1)
        // synchronous = FULL is 2.
        let synchronous = try connection.scalarInt("PRAGMA synchronous")
        XCTAssertEqual(synchronous, 2)
    }

    func testForeignKeysAreEnforced() throws {
        let database = try makeTestDatabase()
        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)
        try Migration.migrate(connection)

        try connection.execute(
            """
            CREATE TABLE parent (id TEXT PRIMARY KEY NOT NULL);
            CREATE TABLE child (
                id TEXT PRIMARY KEY NOT NULL,
                parent_id TEXT NOT NULL REFERENCES parent (id)
            );
            """
        )

        XCTAssertThrowsError(
            try connection.execute("INSERT INTO child (id, parent_id) VALUES ('c1', 'missing')")
        ) { error in
            guard case StoreError.sqlite(let code, _) = error else {
                return XCTFail("expected a sqlite error, got \(error)")
            }
            XCTAssertEqual(code & 0xFF, Int32(SQLITE_CONSTRAINT))
        }

        try connection.execute("INSERT INTO parent (id) VALUES ('p1')")
        XCTAssertNoThrow(
            try connection.execute("INSERT INTO child (id, parent_id) VALUES ('c1', 'p1')")
        )
    }
}

private let tableCountSQL = """
    SELECT count(*) FROM sqlite_master
    WHERE type = 'table' AND name IN ('shop', 'onboarding_draft')
    """
