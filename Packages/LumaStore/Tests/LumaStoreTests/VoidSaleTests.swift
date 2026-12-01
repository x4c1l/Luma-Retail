import XCTest
import LumaDomain
@testable import LumaStore

/// SAL-06 end to end: a full void writes one audit row, reverses exactly the
/// original stock movements, never recalculates money, and is idempotent by
/// operation key (LR-3.4).
final class VoidSaleTests: XCTestCase {
    private func makeStore(
        ppnRateBasisPoints: Int = 0,
        price: Int64 = 10_000,
        opening: Quantity? = Quantity(thousandths: 100_000),
        timeZoneIdentifier: String = "Asia/Jakarta"
    ) async throws -> (TestDatabase, LumaStore, Product) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(
            try Shop(
                name: "Warung Bu Sari",
                timeZoneIdentifier: timeZoneIdentifier,
                ppnEnabled: ppnRateBasisPoints > 0,
                ppnRateBasisPoints: ppnRateBasisPoints
            )
        )
        let product = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price,
                openingQuantity: opening
            )
        )
        return (database, store, product)
    }

    private func addBoxUnit(_ store: LumaStore, product: Product) async throws -> ProductUnit {
        try await store.createUnit(
            UnitDraft(
                productID: product.id,
                label: "dus",
                factor: Quantity(thousandths: 40_000),
                sellingPriceRupiah: 380_000
            )
        )
    }

    private func money(_ rupiah: Int64) -> Money { Money(rupiah: rupiah) }

    /// One cash sale of `quantityThousandths` base units.
    private func sell(
        _ store: LumaStore,
        product: Product,
        quantityThousandths: Int64
    ) async throws -> Sale {
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: quantityThousandths
        )
        return try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
    }

    private func voidRequest(
        _ sale: Sale,
        reason: String = "Salah input",
        operationKey: UUID = UUID(),
        voidedAt: Date? = nil
    ) -> VoidSaleRequest {
        VoidSaleRequest(
            saleID: sale.id,
            operationKey: operationKey,
            reason: reason,
            voidedAt: voidedAt
        )
    }

    // MARK: - The reversal quantity

    /// The balance moved after the sale: another sale took twenty bags out.
    /// The void still returns exactly the three bags the first sale booked, and
    /// the movement records the balance it met.
    func testVoidReversesTheOriginalMovementEvenWhenTheBalanceChanged() async throws {
        let (database, store, product) = try await makeStore()
        let first = try await sell(store, product: product, quantityThousandths: 3_000)
        _ = try await sell(store, product: product, quantityThousandths: 20_000)

        let beforeVoid = try await store.stockMovements(productID: product.id)
        let original = try XCTUnwrap(
            beforeVoid.first { $0.kind == .sale && $0.sourceReference == first.reference }
        )

        let voided = try await store.voidSale(voidRequest(first, reason: "Pembeli batal"))

        XCTAssertEqual(voided.status, .voided)
        XCTAssertEqual(voided.void?.reason, "Pembeli batal")
        XCTAssertEqual(voided.void?.saleID, first.id)

        let movements = try await store.stockMovements(productID: product.id)
        let reversal = try XCTUnwrap(movements.last)
        XCTAssertEqual(reversal.kind, .void)
        XCTAssertEqual(reversal.quantityDelta, Quantity(thousandths: 3_000))
        XCTAssertEqual(reversal.balanceBefore, Quantity(thousandths: 77_000))
        XCTAssertEqual(reversal.balanceAfter, Quantity(thousandths: 80_000))
        XCTAssertEqual(reversal.sourceReference, original.id.uuidString)
        XCTAssertEqual(reversal.reason, "Pembeli batal")

        let balance = try await store.product(id: product.id)?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 80_000))

        // The sale it did not touch is still paid and still owns its movement.
        let others = movements.filter { $0.kind == .sale }
        XCTAssertEqual(others.count, 2)
        XCTAssertEqual(others.last?.quantityDelta, Quantity(thousandths: -20_000))
        await store.close()
        _ = database
    }

    /// Two lines of the same product on different units are two movements. Both
    /// come back, each pointed at its own original.
    func testVoidReversesEveryLineOfTheSameProduct() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await addBoxUnit(store, product: product)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        _ = try await store.addToCart(
            productID: product.id,
            unitID: box.id,
            quantityThousandths: 1_000
        )
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.lines.count, 2)

        _ = try await store.voidSale(voidRequest(sale))

        let movements = try await store.stockMovements(productID: product.id)
        let originals = movements.filter { $0.kind == .sale }
        let reversals = movements.filter { $0.kind == .void }
        XCTAssertEqual(originals.count, 2)
        XCTAssertEqual(reversals.count, 2)
        XCTAssertEqual(
            Set(reversals.map(\.quantityDelta)),
            [Quantity(thousandths: 2_000), Quantity(thousandths: 40_000)]
        )
        XCTAssertEqual(
            Set(reversals.compactMap(\.sourceReference)),
            Set(originals.map { $0.id.uuidString })
        )
        let balance = try await store.product(id: product.id)?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 100_000))
        await store.close()
        _ = database
    }

    // MARK: - Idempotency

    /// The same operation key twice is one void: the second call returns the
    /// recorded row and posts no movement.
    func testARepeatedOperationKeyReturnsTheRecordedVoid() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, quantityThousandths: 2_000)
        let key = UUID()

        let first = try await store.voidSale(voidRequest(sale, operationKey: key))
        let movementsAfterFirst = try await store.stockMovements(productID: product.id)
        let second = try await store.voidSale(voidRequest(sale, operationKey: key))

        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.void?.operationKey, key)
        XCTAssertEqual(second.void?.voidedAt, first.void?.voidedAt)
        XCTAssertEqual(second.status, .voided)
        let movementsAfterRetry = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movementsAfterRetry, movementsAfterFirst)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale_void"), 1)
        XCTAssertEqual(
            try connection.scalarInt("SELECT count(*) FROM stock_movement WHERE kind = 'void'"),
            1
        )
        await store.close()
    }

    /// A different key on an already voided sale is a real second cancellation,
    /// and it must not write anything.
    func testASecondVoidWithADifferentKeyIsRejected() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, quantityThousandths: 2_000)
        _ = try await store.voidSale(voidRequest(sale, operationKey: UUID()))

        do {
            _ = try await store.voidSale(voidRequest(sale, operationKey: UUID()))
            XCTFail("a second void of the same sale must be refused")
        } catch let error as StoreError {
            XCTAssertEqual(error, .saleAlreadyVoided)
        }

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale_void"), 1)
        XCTAssertEqual(
            try connection.scalarInt("SELECT count(*) FROM stock_movement WHERE kind = 'void'"),
            1
        )
        let stored = try await store.sale(id: sale.id)
        XCTAssertEqual(stored?.status, .voided)
        await store.close()
    }

    // MARK: - Rules

    func testAnEmptyReasonIsRejectedAndNothingIsWritten() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, quantityThousandths: 2_000)

        do {
            _ = try await store.voidSale(voidRequest(sale, reason: "   \n "))
            XCTFail("a blank reason must be refused")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }

        let stored = try await store.sale(id: sale.id)
        XCTAssertEqual(stored?.status, .paid)
        XCTAssertNil(stored?.void)
        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale_void"), 0)
        XCTAssertEqual(
            try connection.scalarInt("SELECT count(*) FROM stock_movement WHERE kind = 'void'"),
            0
        )
        await store.close()
    }

    func testVoidOfAnUnknownSaleIsRejected() async throws {
        let (database, store, _) = try await makeStore()
        do {
            _ = try await store.voidSale(
                VoidSaleRequest(saleID: UUID(), operationKey: UUID(), reason: "Salah input")
            )
            XCTFail("an unknown sale must be refused")
        } catch let error as StoreError {
            XCTAssertEqual(error, .saleNotFound)
        }
        await store.close()
        _ = database
    }

    /// A zero sale is saved without a payment method but its stock was taken
    /// all the same, so it can be voided.
    func testAZeroSaleWithoutAMethodCanBeVoided() async throws {
        let (database, store, product) = try await makeStore(opening: nil)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 10_000))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: nil)
        )
        XCTAssertEqual(sale.total, .zero)
        XCTAssertNil(sale.payment.method)
        let oversold = try await store.product(id: product.id)?.balance
        XCTAssertEqual(oversold, Quantity(thousandths: -1_000))

        let voided = try await store.voidSale(voidRequest(sale, reason: "Batal jual"))

        XCTAssertEqual(voided.status, .voided)
        XCTAssertNil(voided.payment.method)
        XCTAssertEqual(voided.payment.amount, .zero)
        let returned = try await store.product(id: product.id)?.balance
        XCTAssertEqual(returned, Quantity.zero)
        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.map(\.kind), [.sale, .void])
        XCTAssertEqual(movements.last?.quantityDelta, Quantity(thousandths: 1_000))
        await store.close()
        _ = database
    }

    /// The sale and its payment are the audit trail: only the status and the
    /// void row change.
    func testTheSaleAndPaymentStillStandAfterTheVoid() async throws {
        let (database, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        _ = try await store.setCartDiscount(.amount(money(1_000)))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )

        let voided = try await store.voidSale(voidRequest(sale, reason: "Pembeli batal"))

        XCTAssertEqual(voided.id, sale.id)
        XCTAssertEqual(voided.reference, sale.reference)
        XCTAssertEqual(voided.subtotal, sale.subtotal)
        XCTAssertEqual(voided.discount, sale.discount)
        XCTAssertEqual(voided.discountAmount, sale.discountAmount)
        XCTAssertEqual(voided.taxAmount, sale.taxAmount)
        XCTAssertEqual(voided.total, sale.total)
        XCTAssertEqual(voided.lines, sale.lines)
        XCTAssertEqual(voided.payment.id, sale.payment.id)
        XCTAssertEqual(voided.payment.amount, sale.payment.amount)
        XCTAssertEqual(voided.payment.method, .cash)
        XCTAssertEqual(voided.status, .voided)
        XCTAssertEqual(voided.businessDate, sale.businessDate)

        // And the money columns are untouched on disk, not just in the read.
        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM payment"), 1)
        XCTAssertEqual(
            try connection.scalarInt("SELECT total_rupiah FROM sale"),
            sale.total.rupiah
        )
        XCTAssertEqual(
            try connection.scalarInt("SELECT subtotal_rupiah FROM sale"),
            sale.subtotal.rupiah
        )
        XCTAssertEqual(
            try connection.scalarInt("SELECT amount_rupiah FROM payment"),
            sale.payment.amount.rupiah
        )
        XCTAssertEqual(
            try connection.scalarText("SELECT status FROM sale"),
            "voided"
        )
        XCTAssertEqual(try connection.scalarText("PRAGMA integrity_check"), "ok")
        await store.close()
    }

    /// The void is posted on the day it happens, in the shop's time zone, even
    /// when the sale itself was booked on the day before.
    func testTheVoidUsesItsOwnBusinessDate() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, quantityThousandths: 2_000)

        let nextDay = sale.occurredAt.addingTimeInterval(24 * 60 * 60)
        let voided = try await store.voidSale(
            voidRequest(sale, reason: "Batal besok", voidedAt: nextDay)
        )

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Jakarta")
        formatter.dateFormat = "yyyy-MM-dd"

        XCTAssertEqual(voided.void?.businessDate, formatter.string(from: nextDay))
        XCTAssertEqual(voided.businessDate, sale.businessDate)
        XCTAssertNotEqual(voided.void?.businessDate, sale.businessDate)
        XCTAssertEqual(
            voided.void?.voidedAt.timeIntervalSince1970 ?? 0,
            nextDay.timeIntervalSince1970,
            accuracy: 0.001
        )
        await store.close()
        _ = database
    }

    /// Archiving a product does not erase its movements, so its sale can still
    /// be voided and the stock still comes back.
    func testVoidOfAnArchivedProductStillReversesItsStock() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, quantityThousandths: 5_000)
        try await store.archiveProduct(id: product.id)

        _ = try await store.voidSale(voidRequest(sale, reason: "Produk diarsipkan"))

        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.map(\.kind), [.opening, .sale, .void])
        XCTAssertEqual(movements.last?.quantityDelta, Quantity(thousandths: 5_000))
        let balance = try await store.product(id: product.id)?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 100_000))
        await store.close()
        _ = database
    }

    // MARK: - Migrations

    /// v5, v6 and v8 databases all reach v9 with their sale and payment intact
    /// and the void table empty. Nothing is added to `sale` itself.
    func testMigrationsFromFiveSixAndEightReachNineWithTheVoidTable() async throws {
        for start in [Int32(5), 6, 8] {
            let database = try makeTestDatabase()
            let saleID = try makeVersionFiveSale(database)
            let upgrade = try database.rawConnection()
            try applyMigrations(upgrade, upTo: start)
            XCTAssertEqual(try upgrade.scalarInt("PRAGMA user_version"), Int64(start))
            XCTAssertEqual(try upgrade.scalarText("PRAGMA integrity_check"), "ok")
            upgrade.close()

            let store = try database.open()
            let version = try await store.currentSchemaVersion()
            let loaded = try await store.sale(id: saleID)
            XCTAssertNil(loaded?.void)
            XCTAssertEqual(loaded?.status, .paid)
            XCTAssertEqual(loaded?.total, money(30_000))
            XCTAssertEqual(loaded?.payment.amount, money(30_000))
            await store.close()

            let check = try database.rawConnection()
            defer { check.close() }
            XCTAssertEqual(version, 9, "started from v\(start)")
            XCTAssertEqual(
                try check.scalarInt("PRAGMA user_version"),
                9,
                "started from v\(start)"
            )
            XCTAssertEqual(try check.scalarText("PRAGMA integrity_check"), "ok")
            XCTAssertEqual(try check.scalarInt("SELECT count(*) FROM sale"), 1)
            XCTAssertEqual(try check.scalarInt("SELECT count(*) FROM payment"), 1)
            XCTAssertEqual(try check.scalarInt("SELECT count(*) FROM sale_void"), 0)
            XCTAssertEqual(
                try check.scalarInt("SELECT total_rupiah FROM sale"),
                30_000
            )
            XCTAssertEqual(
                try columnNames("sale", connection: check),
                [
                    "id", "shop_id", "reference", "checkout_uuid", "occurred_at_ms",
                    "business_date", "subtotal_rupiah", "total_rupiah", "status",
                    "shop_name", "receipt_header", "receipt_footer", "discount_type",
                    "discount_value", "discount_amount_rupiah", "tax_rate_basis_points",
                    "tax_base_rupiah", "tax_amount_rupiah",
                ],
                "v9 must not add a column to sale: start v\(start)"
            )
            XCTAssertEqual(
                try columnNames("sale_void", connection: check),
                [
                    "id", "sale_id", "operation_key", "reason", "voided_at_ms",
                    "business_date",
                ]
            )
        }
    }
}

private extension VoidSaleTests {
    func columnNames(_ table: String, connection: SQLiteConnection) throws -> [String] {
        let statement = try connection.prepare("PRAGMA table_info(\(table))")
        var names: [String] = []
        while try statement.step() {
            if let name = statement.columnText(1) {
                names.append(name)
            }
        }
        return names
    }

    /// A schema v5 database with one paid sale, built before v6 exists.
    func makeVersionFiveSale(_ database: TestDatabase) throws -> UUID {
        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)
        try applyMigrations(connection, upTo: 5)

        let shopID = UUID()
        let productID = UUID()
        let unitID = UUID()
        let saleID = UUID()
        let lineID = UUID()
        try connection.execute("""
            INSERT INTO shop (id, name, currency_code, time_zone, created_at_ms, updated_at_ms)
            VALUES ('\(shopID.uuidString)', 'Warung Lama', 'IDR', 'Asia/Jakarta', 1, 1)
            """)
        try connection.execute("""
            INSERT INTO product (
                id, shop_id, name, search_key, is_active, category,
                base_increment_thousandths, last_cost_rupiah, cost_source,
                created_at_ms, updated_at_ms, archived_at_ms
            ) VALUES ('\(productID.uuidString)', '\(shopID.uuidString)', 'Kopi Lama',
                      'kopi lama', 1, NULL, 1000, NULL, NULL, 1, 1, NULL)
            """)
        try connection.execute("""
            INSERT INTO product_unit (
                id, product_id, label, factor_thousandths, is_base,
                selling_price_rupiah, is_active, created_at_ms, updated_at_ms
            ) VALUES ('\(unitID.uuidString)', '\(productID.uuidString)', 'bungkus',
                      1000, 1, 15000, 1, 1, 1)
            """)
        try connection.execute("""
            INSERT INTO sale (
                id, shop_id, reference, checkout_uuid, occurred_at_ms,
                business_date, subtotal_rupiah, total_rupiah, status,
                shop_name, receipt_header, receipt_footer
            ) VALUES ('\(saleID.uuidString)', '\(shopID.uuidString)', 'LR-20261130-0001',
                      '\(UUID().uuidString)', 1, '2026-11-30', 30000, 30000, 'paid',
                      'Warung Lama', '', '')
            """)
        try connection.execute("""
            INSERT INTO sale_line (
                id, sale_id, product_id, product_unit_id, product_name, unit_label,
                quantity_thousandths, unit_price_rupiah, line_gross_rupiah,
                unit_cost_rupiah, position, created_at_ms
            ) VALUES ('\(lineID.uuidString)', '\(saleID.uuidString)',
                      '\(productID.uuidString)', '\(unitID.uuidString)', 'Kopi Lama',
                      'bungkus', 2000, 15000, 30000, NULL, 0, 1)
            """)
        try connection.execute("""
            INSERT INTO payment (
                id, sale_id, method, amount_rupiah, occurred_at_ms, confirmed_at_ms
            ) VALUES ('\(UUID().uuidString)', '\(saleID.uuidString)', 'cash', 30000, 1, NULL)
            """)
        return saleID
    }

    func applyMigrations(_ connection: SQLiteConnection, upTo version: Int32) throws {
        let recorded = try connection.scalarInt("PRAGMA user_version")
        for migration in Migration.all
        where migration.version <= version && Int64(migration.version) > recorded {
            try connection.withWriteTransaction {
                try connection.execute(migration.sql)
                try connection.execute("PRAGMA user_version = \(migration.version)")
            }
        }
    }
}
