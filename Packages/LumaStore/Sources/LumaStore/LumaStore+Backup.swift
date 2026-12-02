import CSQLite
import Foundation

extension LumaStore {
    private enum BackupLimits {
        static let maxEnvelopeBytes = 128 * 1024 * 1024
        static let minPayloadBytes = 100
        static let maxPayloadBytes = 64 * 1024 * 1024
        static let maxProducts = 200_000
        static let maxSales = 1_000_000
        static let maxMovements = 2_000_000
        static let sqliteHeaderMagic = Data("SQLite format 3\0".utf8)
    }

    // MARK: - Recovery at startup

    /// Recovers from an interrupted restore on startup while distinguishing
    /// unfinished replacements from verified, finalized restores.
    ///
    /// - If `committedMarkerURL` exists, the replacement already passed
    ///   verification and was finalized: never reinstate `rollbackURL` and never
    ///   delete the live database or its `-wal`/`-shm` sidecars; clean up
    ///   leftover `rollbackURL` first and `committedMarkerURL` second.
    /// - If `rollbackURL` exists without `committedMarkerURL`, the swap was
    ///   interrupted before verification and final commit completed (even if
    ///   the main file on disk looks structurally healthy), so reinstate
    ///   `rollbackURL`.
    static func recoverInterruptedRestoreIfNeeded(
        at databaseURL: URL,
        fileManager: FileManager = .default,
        removeResidueItem: ((URL) throws -> Void)? = nil
    ) throws {
        let rollbackURL = rollbackDatabaseURL(for: databaseURL)
        let committedURL = committedMarkerURL(for: databaseURL)
        let rollbackExists = fileManager.fileExists(atPath: rollbackURL.path)
        let committedExists = fileManager.fileExists(atPath: committedURL.path)

        if committedExists {
            do {
                if rollbackExists {
                    let remove = removeResidueItem ?? { try fileManager.removeItem(at: $0) }
                    try remove(rollbackURL)
                }
                removeSQLiteSidecars(at: rollbackURL, fileManager: fileManager)
                if !fileManager.fileExists(atPath: rollbackURL.path),
                   fileManager.fileExists(atPath: committedURL.path) {
                    try? fileManager.removeItem(at: committedURL)
                }
            } catch {
                // Keep committedURL intact so subsequent startups still know
                // the restore was finalized and never reinstate rollback or
                // discard WAL data.
            }
            return
        }

        guard rollbackExists else {
            return
        }

        removeSQLiteSidecars(at: databaseURL, fileManager: fileManager)
        if fileManager.fileExists(atPath: databaseURL.path) {
            try fileManager.removeItem(at: databaseURL)
        }
        try fileManager.moveItem(at: rollbackURL, to: databaseURL)
        removeSQLiteSidecars(at: rollbackURL, fileManager: fileManager)
    }

    // MARK: - Export (D24)

    /// Creates a consistent, protected `.lumabackup` file inside a temporary
    /// staging directory. Caller must invoke `artifact.cleanup()` after export
    /// completes, cancels, or fails.
    public func exportBackupToStaging(appVersion: String? = nil) async throws -> ExportedBackupArtifact {
        let stagingDir = try Self.makeProtectedStagingDirectory()
        do {
            let shop = try readShopForExport()
            let fileName = Self.suggestedExportFilename(shopName: shop.name)
            let destinationURL = stagingDir.appendingPathComponent(fileName)
            let metadata = try buildBackupFile(to: destinationURL, shop: shop, appVersion: appVersion)
            return ExportedBackupArtifact(
                fileURL: destinationURL,
                stagingDirectoryURL: stagingDir,
                metadata: metadata
            )
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            throw error
        }
    }

    /// Exports a `.lumabackup` directly to `destinationURL` (used by tests and
    /// direct export paths). Cleans up staging files automatically.
    public func exportBackup(to destinationURL: URL, appVersion: String? = nil) async throws -> BackupMetadata {
        let shop = try readShopForExport()
        return try buildBackupFile(to: destinationURL, shop: shop, appVersion: appVersion)
    }

    private func readShopForExport() throws -> Shop {
        let statement = try connection.prepare("""
            SELECT id, name, phone, currency_code, time_zone, ppn_enabled,
                   ppn_rate_basis_points, receipt_header, receipt_footer,
                   created_at_ms, updated_at_ms
            FROM shop
            LIMIT 1
            """)
        guard try statement.step() else {
            throw BackupError.shopNotConfigured
        }
        return try Self.makeShop(from: statement)
    }

    private func buildBackupFile(
        to destinationURL: URL,
        shop: Shop,
        appVersion: String?
    ) throws -> BackupMetadata {
        let tempDir = try Self.makeProtectedStagingDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let snapshotURL = tempDir.appendingPathComponent("snapshot.sqlite")
        try Self.snapshotDatabase(from: connection, to: snapshotURL)

        // Strip transient onboarding drafts (which hold phone_consent) from the
        // exported snapshot so consent and transient setup state never leak.
        let snapshotConnection = try SQLiteConnection(path: snapshotURL.path)
        let productCount: Int
        let saleCount: Int
        let movementCount: Int
        let schemaVersion: Int32
        do {
            try snapshotConnection.execute("PRAGMA foreign_keys = ON")
            try snapshotConnection.execute("DELETE FROM onboarding_draft")
            schemaVersion = Int32(try snapshotConnection.scalarInt("PRAGMA user_version"))
            productCount = Int(try snapshotConnection.scalarInt("SELECT count(*) FROM product"))
            saleCount = Int(try snapshotConnection.scalarInt("SELECT count(*) FROM sale"))
            movementCount = Int(try snapshotConnection.scalarInt("SELECT count(*) FROM stock_movement"))
        } catch {
            snapshotConnection.close()
            throw error
        }
        snapshotConnection.close()

        let sqliteBytes = try Data(contentsOf: snapshotURL)
        let sha256 = LumaSHA256.hexDigest(of: sqliteBytes)
        let exportedAtMs = Date().epochMilliseconds
        let metadata = BackupMetadata(
            shopName: shop.name,
            exportedAtMs: exportedAtMs,
            productCount: productCount,
            saleCount: saleCount,
            stockMovementCount: movementCount
        )
        let envelope = BackupEnvelope(
            schemaVersion: schemaVersion,
            exportedAtMs: exportedAtMs,
            appVersion: appVersion,
            metadata: metadata,
            payloadSHA256: sha256,
            payload: sqliteBytes.base64EncodedString()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(envelope)
        try encoded.write(to: destinationURL, options: [.atomic])
        Self.applyFileProtection(to: destinationURL)
        return metadata
    }

    // MARK: - Inspect & stage (D25 preview)

    /// Copies the candidate file into protected staging storage, verifies
    /// signature, version, checksum, bounds, schema, foreign keys, balances,
    /// monetary invariants, and singleton shop before returning a D25 preview.
    public func inspectBackup(at fileURL: URL) async throws -> StagedBackupPreview {
        let stagingDir = try Self.makeProtectedStagingDirectory()
        do {
            let stagedCopyURL = stagingDir.appendingPathComponent("candidate.lumabackup")
            try FileManager.default.copyItem(at: fileURL, to: stagedCopyURL)
            Self.applyFileProtection(to: stagedCopyURL)

            let attributes = try FileManager.default.attributesOfItem(atPath: stagedCopyURL.path)
            if let fileSize = attributes[.size] as? Int64,
               fileSize <= 0 || fileSize > Int64(BackupLimits.maxEnvelopeBytes) {
                throw fileSize <= 0 ? BackupError.invalidFileFormat : BackupError.fileTooLarge
            }

            let rawEnvelopeData = try Data(contentsOf: stagedCopyURL)
            guard !rawEnvelopeData.isEmpty else {
                throw BackupError.invalidFileFormat
            }
            guard rawEnvelopeData.count <= BackupLimits.maxEnvelopeBytes else {
                throw BackupError.fileTooLarge
            }

            let envelope: BackupEnvelope
            do {
                envelope = try JSONDecoder().decode(BackupEnvelope.self, from: rawEnvelopeData)
            } catch {
                throw BackupError.invalidFileFormat
            }

            guard envelope.magic == BackupEnvelope.expectedMagic else {
                throw BackupError.invalidFileFormat
            }
            if let minReader = envelope.minimumReaderVersion,
               minReader > BackupEnvelope.currentFormatVersion {
                throw BackupError.unsupportedNewerVersion(envelope.formatVersion)
            }
            if envelope.formatVersion > BackupEnvelope.currentFormatVersion {
                throw BackupError.unsupportedNewerVersion(envelope.formatVersion)
            }
            guard BackupEnvelope.supportedFormatVersions.contains(envelope.formatVersion) else {
                throw BackupError.invalidFileFormat
            }
            if let encoding = envelope.payloadEncoding, encoding != "sqlite-base64" {
                throw BackupError.invalidFileFormat
            }
            guard envelope.schemaVersion >= 1 else {
                throw BackupError.invalidFileFormat
            }
            if envelope.schemaVersion > Migration.latestVersion {
                throw BackupError.unsupportedNewerVersion(Int(envelope.schemaVersion))
            }

            guard let payloadData = Data(base64Encoded: envelope.payload) else {
                throw BackupError.checksumMismatch
            }
            guard payloadData.count <= BackupLimits.maxPayloadBytes else {
                throw BackupError.fileTooLarge
            }
            guard LumaSHA256.hexDigest(of: payloadData) == envelope.payloadSHA256.lowercased() else {
                throw BackupError.checksumMismatch
            }
            guard payloadData.count >= BackupLimits.minPayloadBytes,
                  payloadData.prefix(BackupLimits.sqliteHeaderMagic.count) == BackupLimits.sqliteHeaderMagic else {
                throw BackupError.corruptedData("Isi cadangan SQLite tidak valid atau terpotong.")
            }

            let stagedDBURL = stagingDir.appendingPathComponent("staged.sqlite")
            try payloadData.write(to: stagedDBURL, options: [.atomic])
            Self.applyFileProtection(to: stagedDBURL)

            let validated = try Self.validateAndPrepareStagedDatabase(
                at: stagedDBURL,
                envelope: envelope,
                stagingDirectoryURL: stagingDir
            )
            return validated
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            throw error
        }
    }

    // MARK: - Recovery-safe replace (D25 confirm)

    /// Atomically replaces the active store with `staged` on the serialized
    /// actor queue while keeping the pre-restore store recoverable until the
    /// replacement opens and passes integrity checks.
    public func replaceStore(
        using staged: StagedBackupPreview,
        fault: RestoreFaultPoint? = nil
    ) async throws -> Shop {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: staged.stagedDatabaseURL.path) else {
            throw BackupError.restoreFailed("File cadangan sementara sudah tidak tersedia. Pilih ulang file.")
        }

        // Re-validate staged DB before closing the live connection.
        _ = try Self.verifyLiveCandidateConnection(at: staged.stagedDatabaseURL)

        let rollbackURL = Self.rollbackDatabaseURL(for: databaseURL)
        let committedURL = Self.committedMarkerURL(for: databaseURL)

        if fileManager.fileExists(atPath: committedURL.path) {
            if fileManager.fileExists(atPath: rollbackURL.path) {
                do {
                    try Self.removeRollbackItem(at: rollbackURL, fileManager: fileManager, fault: nil)
                } catch {
                    throw BackupError.restoreFailed("Residu pemulihan sebelumnya belum dapat dibersihkan.")
                }
            }
            Self.removeSQLiteSidecars(at: rollbackURL, fileManager: fileManager)
            do {
                try fileManager.removeItem(at: committedURL)
            } catch {
                throw BackupError.restoreFailed("Penanda pemulihan sebelumnya belum dapat dibersihkan.")
            }
        } else {
            Self.removeSQLiteSidecars(at: rollbackURL, fileManager: fileManager)
            if fileManager.fileExists(atPath: rollbackURL.path) {
                try fileManager.removeItem(at: rollbackURL)
            }
        }

        // Flush WAL and close the active connection before touching files.
        try? connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        connection.close()

        let hadOriginal = fileManager.fileExists(atPath: databaseURL.path)
        if hadOriginal {
            do {
                try fileManager.moveItem(at: databaseURL, to: rollbackURL)
                Self.removeSQLiteSidecars(at: databaseURL, fileManager: fileManager)
            } catch {
                // Reopen original if moving to rollback failed.
                if let reopened = try? SQLiteConnection(path: databaseURL.path) {
                    try? Self.configure(reopened)
                    self.connection = reopened
                }
                throw BackupError.restoreFailed("Gagal menyiapkan cadangan pengaman sebelum pemulihan.")
            }
        }

        let newConnection: SQLiteConnection
        let restoredShop: Shop
        do {
            if fault == .duringFileCopy {
                // Simulate a partial/interrupted file copy on disk.
                try Data("corrupted".utf8).write(to: databaseURL, options: [.atomic])
                throw BackupError.restoreFailed("Pemulihan terhenti saat menyalin database.")
            }

            try fileManager.copyItem(at: staged.stagedDatabaseURL, to: databaseURL)
            Self.applyFileProtection(to: databaseURL)

            if fault == .duringVerificationAfterSwap {
                throw BackupError.restoreFailed("Verifikasi store pengganti gagal.")
            }

            let verified = try Self.openAndVerifyReplacedDatabase(at: databaseURL)
            newConnection = verified.0
            restoredShop = verified.1

            if fault == .duringFinalCommitMarker {
                newConnection.close()
                throw BackupError.restoreFailed("Gagal menulis penanda akhir pemulihan.")
            }

            do {
                let markerData = Data(restoredShop.id.uuidString.utf8)
                try markerData.write(to: committedURL, options: [.atomic])
                Self.applyFileProtection(to: committedURL, fileManager: fileManager)
            } catch {
                newConnection.close()
                throw BackupError.restoreFailed("Gagal mengamankan status akhir pemulihan.")
            }
        } catch {
            // Final commit marker was NOT written: roll back cleanly to the
            // pre-restore store so old data is never lost.
            Self.removeSQLiteSidecars(at: databaseURL, fileManager: fileManager)
            if fileManager.fileExists(atPath: databaseURL.path) {
                try? fileManager.removeItem(at: databaseURL)
            }
            if hadOriginal && fileManager.fileExists(atPath: rollbackURL.path) {
                try? fileManager.moveItem(at: rollbackURL, to: databaseURL)
            }
            if let restoredOriginal = try? SQLiteConnection(path: databaseURL.path) {
                try? Self.configure(restoredOriginal)
                self.connection = restoredOriginal
            }
            staged.cleanup(fileManager: fileManager)
            if let backupError = error as? BackupError {
                throw backupError
            }
            throw BackupError.restoreFailed("Pemulihan gagal dan data sebelumnya tetap dipertahankan.")
        }

        // The replacement is verified and durable on disk (`committedURL` exists).
        // Expose the new connection and clean rollback residue in strict order.
        self.connection = newConnection
        staged.cleanup(fileManager: fileManager)

        do {
            if fileManager.fileExists(atPath: rollbackURL.path) {
                try Self.removeRollbackItem(at: rollbackURL, fileManager: fileManager, fault: fault)
            }
            Self.removeSQLiteSidecars(at: rollbackURL, fileManager: fileManager)
            if !fileManager.fileExists(atPath: rollbackURL.path),
               fileManager.fileExists(atPath: committedURL.path) {
                try? fileManager.removeItem(at: committedURL)
            }
        } catch {
            // Keep committedURL in place alongside uncleaned rollbackURL so
            // startup cleans residue without ever reverting or dropping WAL.
        }
        return restoredShop
    }

    // MARK: - Validation helpers

    private static func validateAndPrepareStagedDatabase(
        at stagedDBURL: URL,
        envelope: BackupEnvelope,
        stagingDirectoryURL: URL
    ) throws -> StagedBackupPreview {
        let conn = try SQLiteConnection(path: stagedDBURL.path)
        defer { conn.close() }

        try conn.execute("PRAGMA foreign_keys = ON")

        let recordedSchema = try Int32(conn.scalarInt("PRAGMA user_version"))
        guard recordedSchema >= 1 else {
            throw BackupError.corruptedData("Skema cadangan tidak valid.")
        }
        guard recordedSchema <= Migration.latestVersion else {
            throw BackupError.unsupportedNewerVersion(Int(recordedSchema))
        }
        if recordedSchema < Migration.latestVersion {
            try Migration.migrate(conn)
        }

        // Never carry transient onboarding drafts / phone_consent into restore.
        try conn.execute("DELETE FROM onboarding_draft")

        // Verify SQLite structural integrity & foreign keys.
        let quickCheck = try conn.scalarText("PRAGMA quick_check")
        guard quickCheck == "ok" else {
            throw BackupError.integrityCheckFailed("Pemeriksaan integritas SQLite gagal.")
        }
        let fkCheck = try conn.prepare("PRAGMA foreign_key_check")
        if try fkCheck.step() {
            throw BackupError.integrityCheckFailed("Relasi data cadangan tidak konsisten.")
        }

        // Singleton shop check + domain validation.
        let shopCount = try conn.scalarInt("SELECT count(*) FROM shop")
        guard shopCount == 1 else {
            throw BackupError.integrityCheckFailed("Cadangan harus berisi tepat satu profil toko.")
        }
        let shopStmt = try conn.prepare("""
            SELECT id, name, phone, currency_code, time_zone, ppn_enabled,
                   ppn_rate_basis_points, receipt_header, receipt_footer,
                   created_at_ms, updated_at_ms
            FROM shop
            LIMIT 1
            """)
        guard try shopStmt.step() else {
            throw BackupError.integrityCheckFailed("Profil toko tidak terbaca.")
        }
        let shop = try makeShop(from: shopStmt)

        let productCount = Int(try conn.scalarInt("SELECT count(*) FROM product"))
        let saleCount = Int(try conn.scalarInt("SELECT count(*) FROM sale"))
        let movementCount = Int(try conn.scalarInt("SELECT count(*) FROM stock_movement"))
        guard productCount <= BackupLimits.maxProducts,
              saleCount <= BackupLimits.maxSales,
              movementCount <= BackupLimits.maxMovements else {
            throw BackupError.fileTooLarge
        }

        if let meta = envelope.metadata {
            guard meta.shopName == shop.name,
                  meta.productCount == productCount,
                  meta.saleCount == saleCount else {
                throw BackupError.integrityCheckFailed("Metadata cadangan tidak cocok dengan isi data.")
            }
            if let metaMovements = meta.stockMovementCount, metaMovements != movementCount {
                throw BackupError.integrityCheckFailed("Jumlah pergerakan stok pada metadata tidak cocok.")
            }
        }

        try validateCatalogAndStockInvariants(conn, shopID: shop.id)
        try validateSalesAndMonetaryInvariants(conn, shopID: shop.id)
        try reconcileSaleCounters(conn, shopID: shop.id)

        // Checkpoint to flush any migration WAL pages into the single staged file.
        try? conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")

        return StagedBackupPreview(
            shopName: shop.name,
            exportedAt: Date(epochMilliseconds: envelope.exportedAtMs),
            formatVersion: envelope.formatVersion,
            schemaVersion: recordedSchema,
            productCount: productCount,
            saleCount: saleCount,
            stockMovementCount: movementCount,
            stagedDatabaseURL: stagedDBURL,
            stagingDirectoryURL: stagingDirectoryURL
        )
    }

    private static func validateCatalogAndStockInvariants(
        _ conn: SQLiteConnection,
        shopID: UUID
    ) throws {
        let wrongShopProducts = try conn.scalarInt(
            "SELECT count(*) FROM product WHERE shop_id <> '\(shopID.uuidString)'"
        )
        guard wrongShopProducts == 0 else {
            throw BackupError.integrityCheckFailed("Produk dalam cadangan tidak cocok dengan toko.")
        }

        let productsWithoutBaseUnit = try conn.scalarInt("""
            SELECT count(*) FROM product p
            WHERE NOT EXISTS (
                SELECT 1 FROM product_unit u
                WHERE u.product_id = p.id AND u.is_base = 1 AND u.is_active = 1
            )
            """)
        guard productsWithoutBaseUnit == 0 else {
            throw BackupError.integrityCheckFailed("Ada produk tanpa satuan dasar aktif.")
        }

        let brokenMovements = try conn.scalarInt("""
            SELECT count(*) FROM stock_movement
            WHERE balance_after_thousandths <> balance_before_thousandths + quantity_delta_thousandths
            """)
        guard brokenMovements == 0 else {
            throw BackupError.integrityCheckFailed("Riwayat mutasi stok tidak konsisten.")
        }

        let mismatchedBalances = try conn.scalarInt("""
            SELECT count(*) FROM product p
            WHERE COALESCE((SELECT quantity_thousandths FROM stock_balance b WHERE b.product_id = p.id), 0)
               <> COALESCE((SELECT sum(quantity_delta_thousandths) FROM stock_movement m WHERE m.product_id = p.id), 0)
            """)
        guard mismatchedBalances == 0 else {
            throw BackupError.integrityCheckFailed("Saldo stok tidak cocok dengan buku mutasi stok.")
        }
    }

    private static func validateSalesAndMonetaryInvariants(
        _ conn: SQLiteConnection,
        shopID: UUID
    ) throws {
        let wrongShopSales = try conn.scalarInt(
            "SELECT count(*) FROM sale WHERE shop_id <> '\(shopID.uuidString)'"
        )
        guard wrongShopSales == 0 else {
            throw BackupError.integrityCheckFailed("Transaksi dalam cadangan tidak cocok dengan toko.")
        }

        let invalidSaleMath = try conn.scalarInt("""
            SELECT count(*) FROM sale s
            WHERE s.tax_base_rupiah <> (s.subtotal_rupiah - s.discount_amount_rupiah)
               OR s.total_rupiah <> (s.tax_base_rupiah + s.tax_amount_rupiah)
               OR s.subtotal_rupiah <> COALESCE((
                    SELECT sum(l.line_gross_rupiah) FROM sale_line l WHERE l.sale_id = s.id
               ), 0)
            """)
        guard invalidSaleMath == 0 else {
            throw BackupError.integrityCheckFailed("Perhitungan subtotal, diskon, PPN, atau total transaksi tidak konsisten.")
        }

        let invalidPayments = try conn.scalarInt("""
            SELECT count(*) FROM sale s
            LEFT JOIN payment p ON p.sale_id = s.id
            WHERE p.id IS NULL OR p.amount_rupiah <> s.total_rupiah
            """)
        guard invalidPayments == 0 else {
            throw BackupError.integrityCheckFailed("Data pembayaran tidak cocok dengan total penjualan.")
        }

        let invalidVoids = try conn.scalarInt("""
            SELECT count(*) FROM sale s
            LEFT JOIN sale_void v ON v.sale_id = s.id
            WHERE (s.status = 'voided' AND v.id IS NULL)
               OR (s.status = 'paid' AND v.id IS NOT NULL)
            """)
        guard invalidVoids == 0 else {
            throw BackupError.integrityCheckFailed("Status pembatalan transaksi tidak konsisten.")
        }
    }

    /// Ensures `sale_counter` is at least the highest sequence found in
    /// restored `LR-YYYYMMDD-NNNN` references (Technical Requirements §2).
    private static func reconcileSaleCounters(_ conn: SQLiteConnection, shopID: UUID) throws {
        let stmt = try conn.prepare(
            "SELECT reference, business_date FROM sale WHERE shop_id = ?"
        )
        try stmt.bindText(shopID.uuidString, at: 1)
        var maxByDateKey: [String: Int64] = [:]
        while try stmt.step() {
            guard let ref = stmt.columnText(0),
                  let parsed = parseReference(ref) else { continue }
            let existing = maxByDateKey[parsed.dateKey] ?? 0
            if parsed.sequence > existing {
                maxByDateKey[parsed.dateKey] = parsed.sequence
            }
        }
        for (dateKey, minSequence) in maxByDateKey {
            let upsert = try conn.prepare("""
                INSERT INTO sale_counter (shop_id, date_key, last_sequence)
                VALUES (?, ?, ?)
                ON CONFLICT(shop_id, date_key) DO UPDATE SET
                    last_sequence = max(sale_counter.last_sequence, excluded.last_sequence)
                """)
            try upsert.bindText(shopID.uuidString, at: 1)
            try upsert.bindText(dateKey, at: 2)
            try upsert.bindInt64(minSequence, at: 3)
            try upsert.run()
        }
    }

    private static func parseReference(_ reference: String) -> (dateKey: String, sequence: Int64)? {
        let parts = reference.split(separator: "-")
        guard parts.count == 3,
              parts[0] == "LR",
              parts[1].count == 8,
              let seq = Int64(parts[2]),
              seq > 0 else {
            return nil
        }
        return (String(parts[1]), seq)
    }

    private static func verifyLiveCandidateConnection(at url: URL) throws -> Shop {
        let conn = try SQLiteConnection(path: url.path)
        defer { conn.close() }
        try conn.execute("PRAGMA foreign_keys = ON")
        guard try conn.scalarText("PRAGMA quick_check") == "ok" else {
            throw BackupError.integrityCheckFailed("Database sementara rusak.")
        }
        let stmt = try conn.prepare("""
            SELECT id, name, phone, currency_code, time_zone, ppn_enabled,
                   ppn_rate_basis_points, receipt_header, receipt_footer,
                   created_at_ms, updated_at_ms
            FROM shop
            LIMIT 1
            """)
        guard try stmt.step() else {
            throw BackupError.integrityCheckFailed("Profil toko tidak ditemukan di database sementara.")
        }
        return try makeShop(from: stmt)
    }

    private static func openAndVerifyReplacedDatabase(at url: URL) throws -> (SQLiteConnection, Shop) {
        let opened = try SQLiteConnection(path: url.path)
        do {
            try Self.configure(opened)
            try Migration.migrate(opened)
            guard try opened.scalarText("PRAGMA quick_check") == "ok" else {
                throw BackupError.integrityCheckFailed("Verifikasi database hasil pemulihan gagal.")
            }
            let fk = try opened.prepare("PRAGMA foreign_key_check")
            if try fk.step() {
                throw BackupError.integrityCheckFailed("Relasi database hasil pemulihan tidak valid.")
            }
            let stmt = try opened.prepare("""
                SELECT id, name, phone, currency_code, time_zone, ppn_enabled,
                       ppn_rate_basis_points, receipt_header, receipt_footer,
                       created_at_ms, updated_at_ms
                FROM shop
                LIMIT 1
                """)
            guard try stmt.step() else {
                throw BackupError.integrityCheckFailed("Profil toko hilang setelah pemulihan.")
            }
            let shop = try makeShop(from: stmt)
            return (opened, shop)
        } catch {
            opened.close()
            throw error
        }
    }

    private static func snapshotDatabase(from source: SQLiteConnection, to destinationURL: URL) throws {
        let dest = try SQLiteConnection(path: destinationURL.path)
        defer { dest.close() }
        try dest.execute("PRAGMA journal_mode = DELETE")
        guard let destHandle = dest.rawHandle,
              let srcHandle = source.rawHandle,
              let backup = sqlite3_backup_init(destHandle, "main", srcHandle, "main") else {
            throw StoreError.sqlite(code: SQLITE_ERROR, message: dest.errorMessageText())
        }
        defer { sqlite3_backup_finish(backup) }
        let result = sqlite3_backup_step(backup, -1)
        guard result == SQLITE_DONE else {
            throw StoreError.sqlite(code: result, message: "Gagal menyalin snapshot cadangan.")
        }
    }

    private static func makeProtectedStagingDirectory(fileManager: FileManager = .default) throws -> URL {
        let dir = fileManager.temporaryDirectory
            .appendingPathComponent("luma-backup-staging-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        applyFileProtection(to: dir, fileManager: fileManager)
        return dir
    }

    private static func applyFileProtection(to url: URL, fileManager: FileManager = .default) {
        #if os(iOS)
        try? fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        #endif
    }

    private static func rollbackDatabaseURL(for databaseURL: URL) -> URL {
        URL(fileURLWithPath: databaseURL.path + ".restore-rollback")
    }

    private static func committedMarkerURL(for databaseURL: URL) -> URL {
        URL(fileURLWithPath: databaseURL.path + ".restore-committed")
    }

    private static func removeRollbackItem(
        at rollbackURL: URL,
        fileManager: FileManager,
        fault: RestoreFaultPoint?
    ) throws {
        if fault == .duringRollbackCleanup {
            throw CocoaError(.fileWriteNoPermission)
        }
        try fileManager.removeItem(at: rollbackURL)
    }

    private static func removeSQLiteSidecars(at databaseURL: URL, fileManager: FileManager) {
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = URL(fileURLWithPath: databaseURL.path + suffix)
            if fileManager.fileExists(atPath: sidecar.path) {
                try? fileManager.removeItem(at: sidecar)
            }
        }
    }

    private static func suggestedExportFilename(shopName: String) -> String {
        let sanitized = shopName
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let prefix = sanitized.isEmpty ? "luma-retail" : String(sanitized.prefix(24))
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "\(prefix)-\(formatter.string(from: Date())).lumabackup"
    }
}
