import XCTest
import LumaDomain
@testable import LumaStore

final class ReceiptTests: XCTestCase {
    /// Shop, one product with an opening balance, and one cart line.
    private func makeStoreWithCart(
        name: String = "Kopi Bubuk",
        price: Int64 = 25_000,
        quantityThousandths: Int64 = 2_000
    ) async throws -> (TestDatabase, LumaStore, Product, Shop) {
        let database = try makeTestDatabase()
        let store = try database.open()
        let shop = try makeShop()
        try await store.saveShop(shop)
        let product = try await store.createProduct(
            ProductDraft(
                name: name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price,
                openingQuantity: Quantity(thousandths: 5_000),
                openingCostRupiah: 18_000
            )
        )
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: quantityThousandths
        )
        return (database, store, product, shop)
    }

    private func checkout(
        _ store: LumaStore,
        method: PaymentMethod? = .cash
    ) async throws -> Sale {
        try await store.checkout(
            CheckoutRequest(
                checkoutID: UUID(),
                method: method,
                confirmedAt: method == .qris ? Date() : nil
            )
        )
    }

    func testReceiptComesFromStoredRowsWithoutWriting() async throws {
        let (database, store, _, shop) = try await makeStoreWithCart()
        let committed = try await checkout(store)

        let connection = try database.rawConnection()
        defer { connection.close() }
        func counts() throws -> [Int64] {
            [
                try connection.scalarInt("SELECT count(*) FROM sale"),
                try connection.scalarInt("SELECT count(*) FROM sale_line"),
                try connection.scalarInt("SELECT count(*) FROM payment"),
                try connection.scalarInt("SELECT count(*) FROM stock_movement")
            ]
        }
        let before = try counts()

        let receipt = try await store.sale(id: committed.id)
        let sale = try XCTUnwrap(receipt)
        XCTAssertEqual(sale.reference, committed.reference)
        XCTAssertEqual(sale.total, Money(rupiah: 50_000))
        XCTAssertEqual(sale.subtotal, Money(rupiah: 50_000))
        XCTAssertEqual(sale.occurredAt, committed.occurredAt)
        XCTAssertEqual(sale.shopName, shop.name)
        XCTAssertEqual(sale.receiptHeader, "")
        XCTAssertEqual(sale.receiptFooter, "")
        XCTAssertEqual(sale.payment.method, .cash)
        XCTAssertEqual(sale.payment.amount, Money(rupiah: 50_000))
        XCTAssertEqual(sale.status, .paid)
        let line = try XCTUnwrap(sale.lines.first)
        XCTAssertEqual(line.productName, "Kopi Bubuk")
        XCTAssertEqual(line.unitLabel, "bungkus")
        XCTAssertEqual(line.quantity, Quantity(thousandths: 2_000))
        XCTAssertEqual(line.unitPrice, Money(rupiah: 25_000))
        XCTAssertEqual(line.lineGross, Money(rupiah: 50_000))

        XCTAssertEqual(try counts(), before, "opening a receipt writes nothing")
        await store.close()
    }

    func testReceiptKeepsSnapshotAfterShopRenameAndProductReprice() async throws {
        let (database, store, product, shop) = try await makeStoreWithCart()
        let committed = try await checkout(store)

        var renamed = shop
        renamed.name = "Warung Baru"
        renamed.updatedAt = Date()
        try await store.saveShop(renamed)

        let update = ProductDraft(
            id: product.id,
            name: "Kopi Mahal",
            baseUnitLabel: "bungkus",
            baseIncrement: .one,
            sellingPriceRupiah: 40_000,
            barcode: nil,
            lastCostRupiah: 18_000,
            costSource: .opening
        )
        _ = try await store.updateProduct(update)

        let stored = try await store.sale(id: committed.id)
        let receipt = try XCTUnwrap(stored)
        XCTAssertEqual(receipt.shopName, "Warung Bu Sari", "the shop name is a snapshot")
        XCTAssertEqual(receipt.total, Money(rupiah: 50_000))
        XCTAssertEqual(receipt.lines.first?.productName, "Kopi Bubuk")
        XCTAssertEqual(receipt.lines.first?.unitPrice, Money(rupiah: 25_000))
        XCTAssertEqual(receipt.lines.first?.lineGross, Money(rupiah: 50_000))

        let recent = try await store.recentSales(limit: 10)
        let summary = try XCTUnwrap(recent.first)
        XCTAssertEqual(summary.reference, committed.reference)
        XCTAssertEqual(summary.total, Money(rupiah: 50_000))
        XCTAssertEqual(summary.method, .cash)
        XCTAssertEqual(summary.status, .paid)
        XCTAssertEqual(summary.itemSummary, "Kopi Bubuk 2 bungkus")
        await store.close()
        _ = database
    }

    func testZeroTotalReceiptHasNoTender() async throws {
        let (database, store, _, _) = try await makeStoreWithCart(price: 0)
        let committed = try await checkout(store, method: nil)

        let stored = try await store.sale(id: committed.id)
        let receipt = try XCTUnwrap(stored)
        XCTAssertEqual(receipt.total, .zero)
        XCTAssertNil(receipt.payment.method)
        XCTAssertEqual(receipt.payment.amount, .zero)

        let recent = try await store.recentSales(limit: 10)
        let summary = try XCTUnwrap(recent.first)
        XCTAssertNil(summary.method)
        await store.close()
        _ = database
    }

    func testVoidedSaleIsMarkedOnTheReceipt() async throws {
        let (database, store, _, _) = try await makeStoreWithCart()
        let committed = try await checkout(store)

        let connection = try database.rawConnection()
        defer { connection.close() }
        try connection.execute(
            "UPDATE sale SET status = 'voided' WHERE id = '\(committed.id.uuidString)'"
        )

        let stored = try await store.sale(id: committed.id)
        let receipt = try XCTUnwrap(stored)
        XCTAssertEqual(receipt.status, .voided)
        let recent = try await store.recentSales(limit: 10)
        let summary = try XCTUnwrap(recent.first)
        XCTAssertEqual(summary.status, .voided)
        await store.close()
    }

    func testRecentSalesAreNewestFirstAndHonourTheLimit() async throws {
        let (database, store, product, _) = try await makeStoreWithCart()
        var references: [String] = []
        for _ in 0..<3 {
            let sale = try await checkout(store)
            references.append(sale.reference)
            _ = try await store.addToCart(
                productID: product.id,
                quantityThousandths: 1_000
            )
        }

        let all = try await store.recentSales(limit: 10)
        XCTAssertEqual(all.map(\.reference), references.reversed())

        let two = try await store.recentSales(limit: 2)
        XCTAssertEqual(two.map(\.reference), [references[2], references[1]])
        await store.close()
        _ = database
    }

    func testRecentSalesSummarizesMultipleLineItemsFromSaleLines() async throws {
        let (database, store, _, _) = try await makeStoreWithCart()
        let sugar = try await store.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "kg",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 10_000
            )
        )
        let tea = try await store.createProduct(
            ProductDraft(
                name: "Teh Celup",
                baseUnitLabel: "kotak",
                sellingPriceRupiah: 4_000
            )
        )
        _ = try await store.addToCart(productID: sugar.id, quantityThousandths: 500)
        _ = try await store.addToCart(productID: tea.id, quantityThousandths: 1_000)
        let sale = try await checkout(store)

        let recent = try await store.recentSales(limit: 5)
        let summary = try XCTUnwrap(recent.first { $0.id == sale.id })
        XCTAssertEqual(summary.itemSummary, "Kopi Bubuk, Gula Pasir, +1 lain")

        let twoItems = LumaStore.summarizeSaleItems([
            (name: "Mi Goreng", quantity: Quantity(thousandths: 1_000), unit: "bks"),
            (name: "Beras", quantity: Quantity(thousandths: 500), unit: "kg"),
        ])
        XCTAssertEqual(twoItems, "Mi Goreng, Beras")
        await store.close()
        _ = database
    }

    func testUpgradeFromVersionFourBackfillsTheShopSnapshot() async throws {
        let database = try makeTestDatabase()
        let saleID = try makeVersionFourSale(database)

        let store = try database.open()
        let version = try await store.currentSchemaVersion()
        XCTAssertEqual(version, Migration.latestVersion)

        let migrated = try await store.sale(id: saleID)
        let receipt = try XCTUnwrap(migrated)
        XCTAssertEqual(receipt.shopName, "Warung Lama")
        XCTAssertEqual(receipt.receiptHeader, "")
        XCTAssertEqual(receipt.receiptFooter, "")
        XCTAssertEqual(receipt.total, Money(rupiah: 30_000))
        XCTAssertEqual(receipt.payment.method, .cash)
        XCTAssertEqual(receipt.lines.first?.productName, "Kopi Lama")

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale_line"), 1)
        XCTAssertEqual(
            try connection.scalarInt("SELECT count(*) FROM payment WHERE method = 'cash'"),
            1
        )
        await store.close()
    }

    func testReceiptTemplateAppliesToFutureSalesAndKeepsOldReceiptSnapshot() async throws {
        let (_, store, product, _) = try await makeStoreWithCart()
        let oldSale = try await checkout(store)
        XCTAssertEqual(oldSale.receiptHeader, "")
        XCTAssertEqual(oldSale.receiptFooter, "")

        let header = "Jl. Melati No. 8\nBuka 06.00 - 21.00"
        let footer = "Terima kasih sudah berbelanja\nSimpan struk ini"
        _ = try await store.saveReceiptTemplate(header: header, footer: footer)

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        let newSale = try await checkout(store)
        XCTAssertEqual(newSale.receiptHeader, header)
        XCTAssertEqual(newSale.receiptFooter, footer)

        let fetchedOld = try await store.sale(id: oldSale.id)
        let reloadedOld = try XCTUnwrap(fetchedOld)
        XCTAssertEqual(reloadedOld.receiptHeader, "")
        XCTAssertEqual(reloadedOld.receiptFooter, "")

        _ = try await store.saveReceiptTemplate(header: nil, footer: nil)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        let resetSale = try await checkout(store)
        XCTAssertEqual(resetSale.receiptHeader, "")
        XCTAssertEqual(resetSale.receiptFooter, "")

        let fetchedNew = try await store.sale(id: newSale.id)
        let reloadedNew = try XCTUnwrap(fetchedNew)
        XCTAssertEqual(reloadedNew.receiptHeader, header)
        XCTAssertEqual(reloadedNew.receiptFooter, footer)

        await store.close()
    }
}

private extension ReceiptTests {
    /// A schema v4 database with one paid sale, built before v5 exists.
    func makeVersionFourSale(_ database: TestDatabase) throws -> UUID {
        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)
        try applyMigrations(connection, upTo: 4)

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
                business_date, subtotal_rupiah, total_rupiah, status
            ) VALUES ('\(saleID.uuidString)', '\(shopID.uuidString)', 'LR-20261130-0001',
                      '\(UUID().uuidString)', 1, '2026-11-30', 30000, 30000, 'paid')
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
