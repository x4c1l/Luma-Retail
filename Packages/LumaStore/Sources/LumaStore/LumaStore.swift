import CSQLite
import Foundation

/// SQLite-backed implementation of the onboarding persistence contract.
///
/// One actor owns one connection, so writes are serialized by construction and
/// reads are bounded to a single statement at a time. Multi-statement work runs
/// inside `BEGIN IMMEDIATE`. Foreign keys and the journal configuration are set
/// on every open (Technical Requirements §2).
public actor LumaStore: OnboardingStore, ProductStore, CartStore, SaleStore, BarcodeStore, StockStore, BackupStore {
    /// Location of the active database file, used for recovery-safe restore.
    public let databaseURL: URL
    /// One connection for every reader and writer of this database file.
    var connection: SQLiteConnection

    /// Opens (or creates) the database at `databaseURL`, recovers any
    /// interrupted restore if needed, applies pending migrations, then serves
    /// reads and writes.
    public init(databaseURL: URL) throws {
        self.databaseURL = databaseURL
        try Self.recoverInterruptedRestoreIfNeeded(at: databaseURL)
        let opened = try SQLiteConnection(path: databaseURL.path)
        try Self.configure(opened)
        try Migration.migrate(opened)
        connection = opened
    }

    /// Closes the connection. The actor is unusable afterwards.
    public func close() {
        connection.close()
    }

    /// Schema version recorded in the database.
    public func currentSchemaVersion() throws -> Int32 {
        try Int32(connection.scalarInt("PRAGMA user_version"))
    }

    // MARK: - OnboardingStore

    public func loadShop() async throws -> Shop? {
        let statement = try connection.prepare(SQL.selectShop)
        guard try statement.step() else {
            return nil
        }
        return try Self.makeShop(from: statement)
    }

    public func saveShop(_ shop: Shop) async throws {
        try connection.withWriteTransaction {
            if let existing = try existingShopIdentifier() {
                guard existing == shop.id else {
                    throw StoreError.shopAlreadyExists
                }
                try updateShop(shop)
            } else {
                try insertShop(shop)
            }
        }
    }

    public func saveReceiptTemplate(header: String?, footer: String?) async throws -> Shop {
        let normalizedHeader = Shop.trimmedOrNil(header)
        let normalizedFooter = Shop.trimmedOrNil(footer)
        let now = Date()
        return try connection.withWriteTransaction {
            guard let existing = try existingShopIdentifier() else {
                throw StoreError.shopNotConfigured
            }
            let statement = try connection.prepare(SQL.updateReceiptTemplate)
            try statement.bindOptionalText(normalizedHeader, at: 1)
            try statement.bindOptionalText(normalizedFooter, at: 2)
            try statement.bindInt64(now.epochMilliseconds, at: 3)
            try statement.bindText(existing.uuidString, at: 4)
            try statement.run()

            let readStatement = try connection.prepare(SQL.selectShop)
            guard try readStatement.step() else {
                throw StoreError.shopNotConfigured
            }
            return try Self.makeShop(from: readStatement)
        }
    }

    public func hasCompletedSetup() async throws -> Bool {
        try connection.scalarInt(SQL.shopCount) > 0
    }

    public func loadOnboardingDraft() async throws -> OnboardingDraft? {
        let statement = try connection.prepare(SQL.selectDraft)
        guard try statement.step() else {
            return nil
        }
        guard
            let rawStep = statement.columnText(0),
            let step = OnboardingStep(rawValue: rawStep)
        else {
            return nil
        }
        let rateValue = statement.columnInt64(5)
        let rate: Int? = statement.isNull(5) ? nil : Int(rateValue)
        return OnboardingDraft(
            step: step,
            shopName: statement.columnText(1) ?? "",
            phone: statement.columnText(2),
            phoneConsent: statement.columnInt64(3) == 1,
            ppnEnabled: statement.columnInt64(4) == 1,
            ppnRateBasisPoints: rate,
            updatedAt: Date(epochMilliseconds: statement.columnInt64(6))
        )
    }

    public func saveOnboardingDraft(_ draft: OnboardingDraft) async throws {
        if let rate = draft.ppnRateBasisPoints {
            try ShopFieldValidator.validatePPNRate(basisPoints: rate)
        }
        try connection.withWriteTransaction {
            let statement = try connection.prepare(SQL.upsertDraft)
            try statement.bindText(draft.step.rawValue, at: 1)
            try statement.bindText(draft.shopName, at: 2)
            try statement.bindOptionalText(draft.phone, at: 3)
            try statement.bindInt64(draft.phoneConsent ? 1 : 0, at: 4)
            try statement.bindInt64(draft.ppnEnabled ? 1 : 0, at: 5)
            try statement.bindOptionalInt64(draft.ppnRateBasisPoints.map(Int64.init), at: 6)
            try statement.bindInt64(draft.updatedAt.epochMilliseconds, at: 7)
            try statement.run()
        }
    }

    public func clearOnboardingDraft() async throws {
        try connection.withWriteTransaction {
            try connection.execute("DELETE FROM onboarding_draft")
        }
    }

    // MARK: - Statements

    private func existingShopIdentifier() throws -> UUID? {
        let statement = try connection.prepare("SELECT id FROM shop LIMIT 1")
        guard try statement.step(), let raw = statement.columnText(0) else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    private func insertShop(_ shop: Shop) throws {
        let statement = try connection.prepare(SQL.insertShop)
        try statement.bindText(shop.id.uuidString, at: 1)
        try statement.bindText(shop.name, at: 2)
        try statement.bindOptionalText(shop.phone, at: 3)
        try statement.bindText(shop.currencyCode, at: 4)
        try statement.bindText(shop.timeZoneIdentifier, at: 5)
        try statement.bindInt64(shop.ppnEnabled ? 1 : 0, at: 6)
        try statement.bindInt64(Int64(shop.ppnRateBasisPoints), at: 7)
        try statement.bindOptionalText(shop.receiptHeader, at: 8)
        try statement.bindOptionalText(shop.receiptFooter, at: 9)
        try statement.bindInt64(shop.createdAt.epochMilliseconds, at: 10)
        try statement.bindInt64(shop.updatedAt.epochMilliseconds, at: 11)
        do {
            try statement.run()
        } catch let StoreError.sqlite(code, _) where (code & 0xFF) == SQLITE_CONSTRAINT {
            throw StoreError.shopAlreadyExists
        }
    }

    private func updateShop(_ shop: Shop) throws {
        let statement = try connection.prepare(SQL.updateShop)
        try statement.bindText(shop.name, at: 1)
        try statement.bindOptionalText(shop.phone, at: 2)
        try statement.bindText(shop.timeZoneIdentifier, at: 3)
        try statement.bindInt64(shop.ppnEnabled ? 1 : 0, at: 4)
        try statement.bindInt64(Int64(shop.ppnRateBasisPoints), at: 5)
        try statement.bindOptionalText(shop.receiptHeader, at: 6)
        try statement.bindOptionalText(shop.receiptFooter, at: 7)
        try statement.bindInt64(shop.updatedAt.epochMilliseconds, at: 8)
        try statement.bindText(shop.id.uuidString, at: 9)
        try statement.run()
    }

    // MARK: - Row mapping

    static func makeShop(from statement: SQLiteStatement) throws -> Shop {
        guard
            let rawID = statement.columnText(0),
            let id = UUID(uuidString: rawID)
        else {
            throw StoreError.invalidValue("Baris toko tidak memiliki UUID yang valid.")
        }
        return try Shop(
            id: id,
            name: statement.columnText(1) ?? "",
            phone: statement.columnText(2),
            currencyCode: statement.columnText(3) ?? Shop.idrCurrencyCode,
            timeZoneIdentifier: statement.columnText(4) ?? TimeZone.current.identifier,
            ppnEnabled: statement.columnInt64(5) == 1,
            ppnRateBasisPoints: Int(statement.columnInt64(6)),
            receiptHeader: statement.columnText(7),
            receiptFooter: statement.columnText(8),
            createdAt: Date(epochMilliseconds: statement.columnInt64(9)),
            updatedAt: Date(epochMilliseconds: statement.columnInt64(10))
        )
    }
}

// MARK: - Connection configuration

extension LumaStore {
    /// Journal and integrity configuration, applied on every open.
    static func configure(_ connection: SQLiteConnection) throws {
        // Write-ahead log keeps committed sales durable across a crash and lets
        // a reader coexist with the single writer.
        try connection.execute("PRAGMA journal_mode = WAL")
        try connection.execute("PRAGMA synchronous = FULL")
        try connection.execute("PRAGMA foreign_keys = ON")
        // Bound how long a statement retries on a locked file.
        try connection.execute("PRAGMA busy_timeout = 5000")
    }
}

// MARK: - SQL

private enum SQL {
    static let selectShop = """
        SELECT id, name, phone, currency_code, time_zone, ppn_enabled,
               ppn_rate_basis_points, receipt_header, receipt_footer,
               created_at_ms, updated_at_ms
        FROM shop
        LIMIT 1
        """

    static let shopCount = "SELECT count(*) FROM shop"

    static let insertShop = """
        INSERT INTO shop (
            id, name, phone, currency_code, time_zone, ppn_enabled,
            ppn_rate_basis_points, receipt_header, receipt_footer,
            created_at_ms, updated_at_ms
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """

    static let updateShop = """
        UPDATE shop
        SET name = ?, phone = ?, time_zone = ?, ppn_enabled = ?,
            ppn_rate_basis_points = ?, receipt_header = ?, receipt_footer = ?,
            updated_at_ms = ?
        WHERE id = ?
        """

    static let updateReceiptTemplate = """
        UPDATE shop
        SET receipt_header = ?, receipt_footer = ?, updated_at_ms = ?
        WHERE id = ?
        """

    static let selectDraft = """
        SELECT step, shop_name, phone, phone_consent, ppn_enabled,
               ppn_rate_basis_points, updated_at_ms
        FROM onboarding_draft
        WHERE singleton = 1
        """

    static let upsertDraft = """
        INSERT INTO onboarding_draft (
            singleton, step, shop_name, phone, phone_consent, ppn_enabled,
            ppn_rate_basis_points, updated_at_ms
        ) VALUES (1, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(singleton) DO UPDATE SET
            step = excluded.step,
            shop_name = excluded.shop_name,
            phone = excluded.phone,
            phone_consent = excluded.phone_consent,
            ppn_enabled = excluded.ppn_enabled,
            ppn_rate_basis_points = excluded.ppn_rate_basis_points,
            updated_at_ms = excluded.updated_at_ms
        """
}

// MARK: - Dates

extension Date {
    init(epochMilliseconds: Int64) {
        self.init(timeIntervalSince1970: Double(epochMilliseconds) / 1000)
    }

    var epochMilliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000).rounded())
    }
}
