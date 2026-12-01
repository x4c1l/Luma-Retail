import Foundation

/// Ordered schema migrations. Each entry runs once, in its own write
/// transaction, and bumps `PRAGMA user_version` inside that transaction so a
/// crash can never record a version whose statements did not commit.
struct Migration {
    let version: Int32
    let sql: String

    static let all: [Migration] = [
        Migration(
            version: 1,
            sql: """
            CREATE TABLE shop (
                id TEXT PRIMARY KEY NOT NULL,
                singleton INTEGER NOT NULL DEFAULT 1 UNIQUE CHECK (singleton = 1),
                name TEXT NOT NULL CHECK (length(trim(name)) > 0),
                phone TEXT,
                currency_code TEXT NOT NULL DEFAULT 'IDR' CHECK (currency_code = 'IDR'),
                time_zone TEXT NOT NULL,
                ppn_enabled INTEGER NOT NULL DEFAULT 0 CHECK (ppn_enabled IN (0, 1)),
                ppn_rate_basis_points INTEGER NOT NULL DEFAULT 0
                    CHECK (ppn_rate_basis_points BETWEEN 0 AND 10000),
                receipt_header TEXT,
                receipt_footer TEXT,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL,
                CHECK (ppn_enabled = 1 OR ppn_rate_basis_points = 0)
            );

            CREATE TABLE onboarding_draft (
                singleton INTEGER PRIMARY KEY NOT NULL CHECK (singleton = 1),
                step TEXT NOT NULL CHECK (step IN ('shopProfile', 'initialSettings')),
                shop_name TEXT NOT NULL DEFAULT '',
                phone TEXT,
                phone_consent INTEGER NOT NULL DEFAULT 0 CHECK (phone_consent IN (0, 1)),
                ppn_enabled INTEGER NOT NULL DEFAULT 0 CHECK (ppn_enabled IN (0, 1)),
                ppn_rate_basis_points INTEGER CHECK (ppn_rate_basis_points BETWEEN 0 AND 10000),
                updated_at_ms INTEGER NOT NULL
            );
            """
        ),
        Migration(version: 2, sql: SchemaV2.sql),
        Migration(version: 3, sql: SchemaV3.sql),
        Migration(version: 4, sql: SchemaV4.sql),
        Migration(version: 5, sql: SchemaV5.sql),
        Migration(version: 6, sql: SchemaV6.sql),
        Migration(version: 7, sql: SchemaV7.sql),
        Migration(version: 8, sql: SchemaV8.sql),
        Migration(version: 9, sql: SchemaV9.sql)
    ]

    static var latestVersion: Int32 {
        all.last?.version ?? 0
    }

    /// Applies every migration newer than the recorded schema version.
    static func migrate(_ connection: SQLiteConnection) throws {
        let recorded = try connection.scalarInt("PRAGMA user_version")
        for migration in all where Int64(migration.version) > recorded {
            try connection.withWriteTransaction {
                try connection.execute(migration.sql)
                try connection.execute("PRAGMA user_version = \(migration.version)")
            }
        }
    }
}
