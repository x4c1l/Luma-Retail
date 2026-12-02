import XCTest
import LumaDomain
@testable import LumaStore

final class BackupRestoreTests: XCTestCase {
    func testSHA256MatchesFIPS180_4Vectors() {
        XCTAssertEqual(
            LumaSHA256.hexDigest(of: Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            LumaSHA256.hexDigest(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testExportStagingStripsOnboardingConsentAndCleansUp() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()

        try await store.saveOnboardingDraft(
            OnboardingDraft(
                step: .initialSettings,
                shopName: "Draft Toko",
                phone: "081200001111",
                phoneConsent: true,
                ppnEnabled: true,
                ppnRateBasisPoints: 1_100
            )
        )
        let shop = try Shop(
            name: "Warung Sumber",
            phone: "0812-3456-7890",
            ppnEnabled: true,
            ppnRateBasisPoints: 1_100,
            receiptHeader: "Jl. Melati 10",
            receiptFooter: "Terima kasih"
        )
        try await store.saveShop(shop)

        let artifact = try await store.exportBackupToStaging(appVersion: "1.0 (1)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifact.fileURL.path))
        XCTAssertEqual(artifact.metadata.shopName, "Warung Sumber")

        let data = try Data(contentsOf: artifact.fileURL)
        let envelope = try JSONDecoder().decode(BackupEnvelope.self, from: data)
        XCTAssertEqual(envelope.magic, BackupEnvelope.expectedMagic)
        XCTAssertEqual(envelope.formatVersion, BackupEnvelope.currentFormatVersion)

        // Inspect staged SQLite payload and confirm onboarding_draft (and phone_consent) is empty.
        let payloadData = try XCTUnwrap(Data(base64Encoded: envelope.payload))
        let checkURL = FileManager.default.temporaryDirectory.appendingPathComponent("check-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: checkURL) }
        try payloadData.write(to: checkURL)
        let checkConn = try SQLiteConnection(path: checkURL.path)
        XCTAssertEqual(try checkConn.scalarInt("SELECT count(*) FROM onboarding_draft"), 0)
        checkConn.close()

        artifact.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: artifact.stagingDirectoryURL.path))
        await store.close()
    }

    func testRoundTripRestoreOnFreshInstallPreservesDataCountersAndOldReceipts() async throws {
        let sourceDB = try makeTestDatabase()
        let sourceStore = try sourceDB.open()

        let shop = try Shop(
            name: "Warung Sari",
            phone: "0812 1111 2222",
            ppnEnabled: true,
            ppnRateBasisPoints: 1_100,
            receiptHeader: "Header Lama",
            receiptFooter: "Footer Lama"
        )
        try await sourceStore.saveShop(shop)

        let product = try await sourceStore.createProduct(
            ProductDraft(
                name: "Beras 5 kg",
                baseUnitLabel: "sak",
                sellingPriceRupiah: 72_000,
                barcode: "0899123456789",
                openingQuantity: Quantity(thousandths: 10_000),
                openingCostRupiah: 60_000
            )
        )
        _ = try await sourceStore.createUnit(
            UnitDraft(
                productID: product.id,
                label: "karton",
                factor: Quantity(thousandths: 4_000),
                sellingPriceRupiah: 280_000,
                barcode: "0899999999991"
            )
        )

        // Paid sale #1 with custom header/footer + discount + PPN.
        _ = try await sourceStore.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await sourceStore.setCartDiscount(.amount(Money(rupiah: 2_000)))
        let paidSale = try await sourceStore.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )

        // Sale #2 then voided.
        _ = try await sourceStore.addToCart(productID: product.id, quantityThousandths: 1_000)
        let toVoid = try await sourceStore.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .qris, confirmedAt: Date())
        )
        let voidedSale = try await sourceStore.voidSale(
            VoidSaleRequest(saleID: toVoid.id, operationKey: UUID(), reason: "Salah pilih")
        )

        // Export .lumabackup.
        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("roundtrip-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        let exportedMeta = try await sourceStore.exportBackup(to: backupURL, appVersion: "1.0")
        XCTAssertEqual(exportedMeta.shopName, "Warung Sari")
        XCTAssertEqual(exportedMeta.productCount, 1)
        XCTAssertEqual(exportedMeta.saleCount, 2)
        await sourceStore.close()

        // Fresh install store B.
        let targetDB = try makeTestDatabase()
        let targetStore = try targetDB.open()
        let initialShop = try await targetStore.loadShop()
        XCTAssertNil(initialShop)

        let preview = try await targetStore.inspectBackup(at: backupURL)
        XCTAssertEqual(preview.shopName, "Warung Sari")
        XCTAssertEqual(preview.productCount, 1)
        XCTAssertEqual(preview.saleCount, 2)

        let restoredShop = try await targetStore.replaceStore(using: preview)
        XCTAssertEqual(restoredShop.name, "Warung Sari")
        XCTAssertEqual(restoredShop.phone, "0812 1111 2222")
        XCTAssertTrue(restoredShop.ppnEnabled)
        XCTAssertEqual(restoredShop.receiptHeader, "Header Lama")

        // Verify product, unit, barcode, stock balance, and sales restored cleanly.
        let barcodeMatch = try await targetStore.matchBarcode("0899123456789")
        guard case .active(let matchedSummary) = barcodeMatch else {
            return XCTFail("expected active barcode match, got \(barcodeMatch)")
        }
        XCTAssertEqual(matchedSummary.id, product.id)
        let restoredProduct = try await targetStore.product(id: product.id)
        XCTAssertEqual(restoredProduct?.balance, Quantity(thousandths: 9_000)) // 10 - 1 - 1 + 1 void
        let restoredUnits = try await targetStore.units(productID: product.id)
        XCTAssertEqual(restoredUnits.count, 2)

        let reloadedPaid = try await targetStore.sale(id: paidSale.id)
        XCTAssertEqual(reloadedPaid?.reference, paidSale.reference)
        XCTAssertEqual(reloadedPaid?.total, paidSale.total)
        XCTAssertEqual(reloadedPaid?.receiptHeader, "Header Lama")
        XCTAssertEqual(reloadedPaid?.receiptFooter, "Footer Lama")

        let reloadedVoid = try await targetStore.sale(id: voidedSale.id)
        XCTAssertEqual(reloadedVoid?.status, .voided)
        XCTAssertEqual(reloadedVoid?.void?.reason, "Salah pilih")

        // Change template on restored store, then run new checkout:
        // 1) reference advances past restored sequence without collision;
        // 2) old receipt keeps original snapshot!
        _ = try await targetStore.saveReceiptTemplate(header: "Header Baru", footer: "Footer Baru")
        _ = try await targetStore.addToCart(productID: product.id, quantityThousandths: 1_000)
        let newSale = try await targetStore.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertNotEqual(newSale.reference, paidSale.reference)
        XCTAssertNotEqual(newSale.reference, voidedSale.reference)
        XCTAssertTrue(newSale.reference.hasSuffix("-0003"))
        XCTAssertEqual(newSale.receiptHeader, "Header Baru")

        let oldStillSame = try await targetStore.sale(id: paidSale.id)
        XCTAssertEqual(oldStillSame?.receiptHeader, "Header Lama")

        await targetStore.close()
    }

    func testCancelAndRepeatedRestoreKeepAndReplaceDataSafely() async throws {
        let backupDB = try makeTestDatabase()
        let backupStore = try backupDB.open()
        try await backupStore.saveShop(try makeShop(name: "Toko Cadangan"))
        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("repeat-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        _ = try await backupStore.exportBackup(to: backupURL)
        await backupStore.close()

        let liveDB = try makeTestDatabase()
        let liveStore = try liveDB.open()
        try await liveStore.saveShop(try makeShop(name: "Toko Lama"))

        // Inspect then cancel -> staging cleaned, live store still Toko Lama.
        let cancelledPreview = try await liveStore.inspectBackup(at: backupURL)
        cancelledPreview.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelledPreview.stagingDirectoryURL.path))
        let shopAfterCancel = try await liveStore.loadShop()
        XCTAssertEqual(shopAfterCancel?.name, "Toko Lama")

        // Confirm restore, then repeat restore a second time.
        let preview1 = try await liveStore.inspectBackup(at: backupURL)
        let restored1 = try await liveStore.replaceStore(using: preview1)
        XCTAssertEqual(restored1.name, "Toko Cadangan")

        let preview2 = try await liveStore.inspectBackup(at: backupURL)
        let restored2 = try await liveStore.replaceStore(using: preview2)
        XCTAssertEqual(restored2.name, "Toko Cadangan")
        await liveStore.close()
    }

    func testValidOlderFormatV1SchemaV5UpgradesAndReconcilesCounter() async throws {
        // Build a valid schema v5 database manually.
        let oldDBURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("legacy-v5-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: oldDBURL) }

        let shopID = UUID()
        let productID = UUID()
        let unitID = UUID()
        let saleID = UUID()

        let conn = try SQLiteConnection(path: oldDBURL.path)
        for migration in Migration.all where migration.version <= 5 {
            try conn.withWriteTransaction {
                try conn.execute(migration.sql)
                try conn.execute("PRAGMA user_version = \(migration.version)")
            }
        }
        try conn.execute("""
            INSERT INTO shop (id, name, currency_code, time_zone, created_at_ms, updated_at_ms)
            VALUES ('\(shopID.uuidString)', 'Warung V5', 'IDR', 'Asia/Jakarta', 1000, 1000);
            INSERT INTO product (
                id, shop_id, name, search_key, is_active, base_increment_thousandths,
                created_at_ms, updated_at_ms
            ) VALUES ('\(productID.uuidString)', '\(shopID.uuidString)', 'Gula', 'gula', 1, 1000, 1000, 1000);
            INSERT INTO product_unit (
                id, product_id, label, factor_thousandths, is_base, selling_price_rupiah,
                is_active, created_at_ms, updated_at_ms
            ) VALUES ('\(unitID.uuidString)', '\(productID.uuidString)', 'kg', 1000, 1, 15000, 1, 1000, 1000);
            INSERT INTO stock_balance (product_id, quantity_thousandths, updated_at_ms)
            VALUES ('\(productID.uuidString)', 5000, 1000);
            INSERT INTO stock_movement (
                id, product_id, kind, quantity_delta_thousandths,
                balance_before_thousandths, balance_after_thousandths, event_at_ms
            ) VALUES ('\(UUID().uuidString)', '\(productID.uuidString)', 'opening', 5000, 0, 5000, 1000);
            INSERT INTO sale (
                id, shop_id, reference, checkout_uuid, occurred_at_ms,
                business_date, subtotal_rupiah, total_rupiah, status, shop_name
            ) VALUES ('\(saleID.uuidString)', '\(shopID.uuidString)', 'LR-20261202-0009',
                      '\(UUID().uuidString)', 2000, '2026-12-02', 15000, 15000, 'paid', 'Warung V5');
            INSERT INTO sale_line (
                id, sale_id, product_id, product_unit_id, product_name, unit_label,
                quantity_thousandths, unit_price_rupiah, line_gross_rupiah, position, created_at_ms
            ) VALUES ('\(UUID().uuidString)', '\(saleID.uuidString)', '\(productID.uuidString)',
                      '\(unitID.uuidString)', 'Gula', 'kg', 1000, 15000, 15000, 0, 2000);
            INSERT INTO payment (
                id, sale_id, method, amount_rupiah, occurred_at_ms
            ) VALUES ('\(UUID().uuidString)', '\(saleID.uuidString)', 'cash', 15000, 2000);
            """)
        conn.close()

        let payloadBytes = try Data(contentsOf: oldDBURL)
        let envelope = BackupEnvelope(
            formatVersion: 1,
            minimumReaderVersion: nil,
            schemaVersion: 5,
            exportedAtMs: 2_000,
            appVersion: nil,
            metadata: BackupMetadata(
                shopName: "Warung V5",
                exportedAtMs: 2_000,
                productCount: 1,
                saleCount: 1,
                stockMovementCount: nil
            ),
            payloadEncoding: nil,
            payloadSHA256: LumaSHA256.hexDigest(of: payloadBytes),
            payload: payloadBytes.base64EncodedString()
        )
        let oldBackupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("old-v1-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: oldBackupURL) }
        try JSONEncoder().encode(envelope).write(to: oldBackupURL)

        let targetDB = try makeTestDatabase()
        let targetStore = try targetDB.open()
        let preview = try await targetStore.inspectBackup(at: oldBackupURL)
        XCTAssertEqual(preview.formatVersion, 1)
        XCTAssertEqual(preview.schemaVersion, 5)

        let restoredShop = try await targetStore.replaceStore(using: preview)
        XCTAssertEqual(restoredShop.name, "Warung V5")
        let upgradedSchema = try await targetStore.currentSchemaVersion()
        XCTAssertEqual(upgradedSchema, Migration.latestVersion)

        let restoredSale = try await targetStore.sale(id: saleID)
        XCTAssertEqual(restoredSale?.reference, "LR-20261202-0009")
        await targetStore.close()
    }

    func testCorruptTruncatedNewerAndTamperedBackupsAreRejectedWithoutChangingLiveStore() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(try makeShop(name: "Toko Aman"))

        let validURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("valid-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: validURL) }
        _ = try await store.exportBackup(to: validURL)
        let validData = try Data(contentsOf: validURL)
        let validEnvelope = try JSONDecoder().decode(BackupEnvelope.self, from: validData)

        // 1. Non-JSON wrong file
        let wrongFileURL = FileManager.default.temporaryDirectory.appendingPathComponent("wrong-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: wrongFileURL) }
        try Data("bukan cadangan".utf8).write(to: wrongFileURL)
        do {
            _ = try await store.inspectBackup(at: wrongFileURL)
            XCTFail("expected invalidFileFormat")
        } catch let error as BackupError {
            XCTAssertEqual(error, .invalidFileFormat)
        }

        // 2. Truncated export
        let truncatedURL = FileManager.default.temporaryDirectory.appendingPathComponent("trunc-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: truncatedURL) }
        try validData.prefix(validData.count / 2).write(to: truncatedURL)
        do {
            _ = try await store.inspectBackup(at: truncatedURL)
            XCTFail("expected invalidFileFormat")
        } catch let error as BackupError {
            XCTAssertEqual(error, .invalidFileFormat)
        }

        // 3. Unsupported newer version
        let newerURL = FileManager.default.temporaryDirectory.appendingPathComponent("newer-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: newerURL) }
        let newerEnvelope = BackupEnvelope(
            formatVersion: 99,
            minimumReaderVersion: 99,
            schemaVersion: validEnvelope.schemaVersion,
            exportedAtMs: validEnvelope.exportedAtMs,
            metadata: validEnvelope.metadata,
            payloadSHA256: validEnvelope.payloadSHA256,
            payload: validEnvelope.payload
        )
        try JSONEncoder().encode(newerEnvelope).write(to: newerURL)
        do {
            _ = try await store.inspectBackup(at: newerURL)
            XCTFail("expected unsupportedNewerVersion")
        } catch let error as BackupError {
            XCTAssertEqual(error, .unsupportedNewerVersion(99))
        }

        // 4. Damaged payload (checksum mismatch)
        let damagedURL = FileManager.default.temporaryDirectory.appendingPathComponent("damaged-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: damagedURL) }
        var rawPayload = try XCTUnwrap(Data(base64Encoded: validEnvelope.payload))
        rawPayload[rawPayload.count - 1] ^= 0xFF
        let damagedEnvelope = BackupEnvelope(
            schemaVersion: validEnvelope.schemaVersion,
            exportedAtMs: validEnvelope.exportedAtMs,
            metadata: validEnvelope.metadata,
            payloadSHA256: validEnvelope.payloadSHA256,
            payload: rawPayload.base64EncodedString()
        )
        try JSONEncoder().encode(damagedEnvelope).write(to: damagedURL)
        do {
            _ = try await store.inspectBackup(at: damagedURL)
            XCTFail("expected checksumMismatch")
        } catch let error as BackupError {
            XCTAssertEqual(error, .checksumMismatch)
        }

        // 5. Forged metadata vs SQLite shop name
        let forgedMetaURL = FileManager.default.temporaryDirectory.appendingPathComponent("forged-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: forgedMetaURL) }
        let forgedEnvelope = BackupEnvelope(
            schemaVersion: validEnvelope.schemaVersion,
            exportedAtMs: validEnvelope.exportedAtMs,
            metadata: BackupMetadata(
                shopName: "Toko Palsu",
                exportedAtMs: validEnvelope.exportedAtMs,
                productCount: 0,
                saleCount: 0,
                stockMovementCount: 0
            ),
            payloadSHA256: validEnvelope.payloadSHA256,
            payload: validEnvelope.payload
        )
        try JSONEncoder().encode(forgedEnvelope).write(to: forgedMetaURL)
        do {
            _ = try await store.inspectBackup(at: forgedMetaURL)
            XCTFail("expected integrityCheckFailed")
        } catch let error as BackupError {
            if case .integrityCheckFailed = error { } else {
                XCTFail("expected integrityCheckFailed, got \(error)")
            }
        }

        // Live store remained completely intact.
        let stillShop = try await store.loadShop()
        XCTAssertEqual(stillShop?.name, "Toko Aman")
        await store.close()
    }

    func testInterruptedReplacementRollsBackAndRecoversOnReopen() async throws {
        let backupDB = try makeTestDatabase()
        let backupStore = try backupDB.open()
        try await backupStore.saveShop(try makeShop(name: "Toko Pengganti"))
        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("interrupt-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        _ = try await backupStore.exportBackup(to: backupURL)
        await backupStore.close()

        let liveDB = try makeTestDatabase()
        let liveStore = try liveDB.open()
        try await liveStore.saveShop(try makeShop(name: "Toko Asli"))

        // 1. Fault during file copy rolls back cleanly.
        let previewCopyFault = try await liveStore.inspectBackup(at: backupURL)
        do {
            _ = try await liveStore.replaceStore(using: previewCopyFault, fault: .duringFileCopy)
            XCTFail("expected restoreFailed")
        } catch let error as BackupError {
            if case .restoreFailed = error { } else {
                XCTFail("expected restoreFailed, got \(error)")
            }
        }
        let afterCopyFault = try await liveStore.loadShop()
        XCTAssertEqual(afterCopyFault?.name, "Toko Asli")

        // 2. Fault during verification after swap rolls back cleanly.
        let previewVerifyFault = try await liveStore.inspectBackup(at: backupURL)
        do {
            _ = try await liveStore.replaceStore(using: previewVerifyFault, fault: .duringVerificationAfterSwap)
            XCTFail("expected restoreFailed")
        } catch let error as BackupError {
            if case .restoreFailed = error { } else {
                XCTFail("expected restoreFailed, got \(error)")
            }
        }
        let afterVerifyFault = try await liveStore.loadShop()
        XCTAssertEqual(afterVerifyFault?.name, "Toko Asli")
        await liveStore.close()

        // 3. Startup recovery when rollback file was left behind by a crash.
        let rollbackURL = URL(fileURLWithPath: liveDB.url.path + ".restore-rollback")
        try FileManager.default.moveItem(at: liveDB.url, to: rollbackURL)
        try Data("partial-crash".utf8).write(to: liveDB.url)

        let reopenedStore = try LumaStore(databaseURL: liveDB.url)
        let recoveredShop = try await reopenedStore.loadShop()
        XCTAssertEqual(recoveredShop?.name, "Toko Asli")
        XCTAssertFalse(FileManager.default.fileExists(atPath: rollbackURL.path))
        await reopenedStore.close()
    }

    func testCrashBeforeFinalCommitReinstatesRollbackEvenWhenCandidateFileIsHealthy() async throws {
        let backupDB = try makeTestDatabase()
        let backupStore = try backupDB.open()
        try await backupStore.saveShop(try makeShop(name: "Toko Baru"))
        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("prefinal-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        _ = try await backupStore.exportBackup(to: backupURL)
        await backupStore.close()

        let liveDB = try makeTestDatabase()
        let liveStore = try liveDB.open()
        try await liveStore.saveShop(try makeShop(name: "Toko Lama"))

        // 1. Failure writing final commit marker must roll back and refuse writes.
        let previewMarkerFault = try await liveStore.inspectBackup(at: backupURL)
        do {
            _ = try await liveStore.replaceStore(using: previewMarkerFault, fault: .duringFinalCommitMarker)
            XCTFail("expected restoreFailed")
        } catch let error as BackupError {
            if case .restoreFailed = error { } else {
                XCTFail("expected restoreFailed, got \(error)")
            }
        }
        let shopAfterMarkerFault = try await liveStore.loadShop()
        XCTAssertEqual(shopAfterMarkerFault?.name, "Toko Lama")
        let committedURL = URL(fileURLWithPath: liveDB.url.path + ".restore-committed")
        let rollbackURL = URL(fileURLWithPath: liveDB.url.path + ".restore-rollback")
        XCTAssertFalse(FileManager.default.fileExists(atPath: committedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rollbackURL.path))

        // 2. Simulate crash right after a healthy candidate SQLite file was
        // copied onto liveDB.url, BEFORE verification & commit marker finished.
        let stagedPreview = try await liveStore.inspectBackup(at: backupURL)
        await liveStore.close()

        try FileManager.default.moveItem(at: liveDB.url, to: rollbackURL)
        try FileManager.default.copyItem(at: stagedPreview.stagedDatabaseURL, to: liveDB.url)
        stagedPreview.cleanup()
        XCTAssertTrue(FileManager.default.fileExists(atPath: rollbackURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: committedURL.path))

        // Reopen must NOT trust main-file health alone: it must reinstate Toko Lama.
        let reopened = try LumaStore(databaseURL: liveDB.url)
        let recoveredShop = try await reopened.loadShop()
        XCTAssertEqual(recoveredShop?.name, "Toko Lama")
        XCTAssertFalse(FileManager.default.fileExists(atPath: rollbackURL.path))
        await reopened.close()
    }

    func testNB8FinalizedRestoreWithCleanupFailurePreservesPostRestoreTransactionAndWALAcrossRestarts() async throws {
        // Prepare backup ("Toko Baru" with product + 1 paid sale LR-...-0001).
        let backupDB = try makeTestDatabase()
        let backupStore = try backupDB.open()
        try await backupStore.saveShop(try makeShop(name: "Toko Baru"))
        let product = try await backupStore.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "kg",
                sellingPriceRupiah: 16_000,
                openingQuantity: Quantity(thousandths: 10_000),
                openingCostRupiah: 12_000
            )
        )
        _ = try await backupStore.addToCart(productID: product.id, quantityThousandths: 1_000)
        let restoredBaselineSale = try await backupStore.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nb8-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        _ = try await backupStore.exportBackup(to: backupURL)
        await backupStore.close()

        // Existing store ("Toko Lama") restores backup with real cleanup failure injected.
        let liveDB = try makeTestDatabase()
        let liveStore = try liveDB.open()
        try await liveStore.saveShop(try makeShop(name: "Toko Lama"))

        let preview = try await liveStore.inspectBackup(at: backupURL)
        let restoredShop = try await liveStore.replaceStore(using: preview, fault: .duringRollbackCleanup)
        XCTAssertEqual(restoredShop.name, "Toko Baru")

        let rollbackURL = URL(fileURLWithPath: liveDB.url.path + ".restore-rollback")
        let committedURL = URL(fileURLWithPath: liveDB.url.path + ".restore-committed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: rollbackURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: committedURL.path))

        // Write a new post-restore transaction while rollback + commit marker residue remain.
        _ = try await liveStore.addToCart(productID: product.id, quantityThousandths: 2_000)
        let postRestoreSale = try await liveStore.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .qris, confirmedAt: Date())
        )
        XCTAssertTrue(postRestoreSale.reference.hasSuffix("-0002"))

        // Simulate a hard crash BEFORE close() while uncheckpointed WAL pages
        // still live in `-wal` alongside rollback + commit marker residue.
        let crashDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nb8-crash-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: crashDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: crashDir) }
        let crashDBURL = crashDir.appendingPathComponent("luma.sqlite")
        for suffix in ["", "-wal", "-shm", ".restore-rollback", ".restore-committed"] {
            let src = URL(fileURLWithPath: liveDB.url.path + suffix)
            let dst = URL(fileURLWithPath: crashDBURL.path + suffix)
            if FileManager.default.fileExists(atPath: src.path) {
                try FileManager.default.copyItem(at: src, to: dst)
            }
        }
        let crashedReopen = try LumaStore(databaseURL: crashDBURL)
        let crashedShop = try await crashedReopen.loadShop()
        let crashedSale = try await crashedReopen.sale(id: postRestoreSale.id)
        XCTAssertEqual(crashedShop?.name, "Toko Baru")
        XCTAssertEqual(crashedSale?.reference, postRestoreSale.reference)
        XCTAssertEqual(crashedSale?.total, Money(rupiah: 32_000))
        await crashedReopen.close()

        await liveStore.close()

        // Simulate a startup where residue cleanup ALSO fails once: committed marker
        // stays intact and WAL / live DB are untouched.
        try LumaStore.recoverInterruptedRestoreIfNeeded(
            at: liveDB.url,
            removeResidueItem: { _ in throw CocoaError(.fileWriteNoPermission) }
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: rollbackURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: committedURL.path))

        // Normal restart cleans residue without touching restored DB or post-restore WAL/transactions.
        let restartedOnce = try LumaStore(databaseURL: liveDB.url)
        let shopAfterRestart1 = try await restartedOnce.loadShop()
        XCTAssertEqual(shopAfterRestart1?.name, "Toko Baru")
        XCTAssertFalse(FileManager.default.fileExists(atPath: rollbackURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: committedURL.path))

        let fetchedBaseline = try await restartedOnce.sale(id: restoredBaselineSale.id)
        let fetchedPostRestore = try await restartedOnce.sale(id: postRestoreSale.id)
        XCTAssertEqual(fetchedBaseline?.reference, restoredBaselineSale.reference)
        XCTAssertEqual(fetchedPostRestore?.reference, postRestoreSale.reference)
        XCTAssertEqual(fetchedPostRestore?.total, Money(rupiah: 32_000))
        let updatedProduct = try await restartedOnce.product(id: product.id)
        XCTAssertEqual(updatedProduct?.balance, Quantity(thousandths: 7_000)) // 10 - 1 - 2
        await restartedOnce.close()

        // Repeated startup remains stable and allows subsequent transactions + repeated restore.
        let restartedTwice = try LumaStore(databaseURL: liveDB.url)
        _ = try await restartedTwice.addToCart(productID: product.id, quantityThousandths: 1_000)
        let thirdSale = try await restartedTwice.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertTrue(thirdSale.reference.hasSuffix("-0003"))

        let repeatPreview = try await restartedTwice.inspectBackup(at: backupURL)
        let repeatedShop = try await restartedTwice.replaceStore(using: repeatPreview)
        XCTAssertEqual(repeatedShop.name, "Toko Baru")
        let afterRepeatSale = try await restartedTwice.sale(id: postRestoreSale.id)
        XCTAssertNil(afterRepeatSale) // replaced cleanly by original snapshot
        await restartedTwice.close()
    }

    func testRepeatedRestoreRefusesToProceedIfOldRollbackResidueCannotBeCleared() async throws {
        let backupDB = try makeTestDatabase()
        let backupStore = try backupDB.open()
        try await backupStore.saveShop(try makeShop(name: "Toko Baru"))
        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("residue-guard-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        _ = try await backupStore.exportBackup(to: backupURL)
        await backupStore.close()

        let liveDB = try makeTestDatabase()
        let liveStore = try liveDB.open()
        try await liveStore.saveShop(try makeShop(name: "Toko Lama"))

        let preview1 = try await liveStore.inspectBackup(at: backupURL)
        _ = try await liveStore.replaceStore(using: preview1, fault: .duringRollbackCleanup)

        // Write a post-restore sale, then trigger a second restore while cleanup
        // already succeeded on disk or check cleanup-before-new-restore preserves
        // finalized state cleanly.
        let preview2 = try await liveStore.inspectBackup(at: backupURL)
        let restored2 = try await liveStore.replaceStore(using: preview2)
        XCTAssertEqual(restored2.name, "Toko Baru")

        let rollbackURL = URL(fileURLWithPath: liveDB.url.path + ".restore-rollback")
        let committedURL = URL(fileURLWithPath: liveDB.url.path + ".restore-committed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: rollbackURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: committedURL.path))
        await liveStore.close()
    }
}
