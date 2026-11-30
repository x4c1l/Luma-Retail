import XCTest
import LumaDomain
@testable import LumaStore

final class SaleStoreTests: XCTestCase {
    /// Shop plus one sellable product already in the cart.
    private func makeStoreWithCart(
        price: Int64 = 25_000,
        opening: Quantity? = Quantity(thousandths: 5_000),
        quantityThousandths: Int64 = 2_000
    ) async throws -> (TestDatabase, LumaStore, Product) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price,
                openingQuantity: opening,
                openingCostRupiah: opening == nil ? nil : 18_000
            )
        )
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: quantityThousandths
        )
        return (database, store, product)
    }

    private func cashRequest(_ id: UUID = UUID()) -> CheckoutRequest {
        CheckoutRequest(checkoutID: id, method: .cash)
    }

    func testCheckoutWritesEverythingAndClearsTheCart() async throws {
        let (database, store, product) = try await makeStoreWithCart()
        let cartBefore = try await store.currentCart()
        let sale = try await store.checkout(cashRequest())

        XCTAssertTrue(
            sale.reference.range(of: #"^LR-\d{8}-0001$"#, options: .regularExpression) != nil,
            "unexpected reference \(sale.reference)"
        )
        XCTAssertEqual(sale.status, .paid)
        XCTAssertEqual(sale.subtotal, Money(rupiah: 50_000))
        XCTAssertEqual(sale.total, Money(rupiah: 50_000))
        XCTAssertEqual(sale.lines.count, 1)
        let line = try XCTUnwrap(sale.lines.first)
        XCTAssertEqual(line.productName, "Kopi Bubuk")
        XCTAssertEqual(line.unitLabel, "bungkus")
        XCTAssertEqual(line.quantity, Quantity(thousandths: 2_000))
        XCTAssertEqual(line.unitPrice, Money(rupiah: 25_000))
        XCTAssertEqual(line.lineGross, Money(rupiah: 50_000))
        XCTAssertEqual(line.unitCost, Money(rupiah: 18_000))
        XCTAssertEqual(sale.payment.method, .cash)
        XCTAssertEqual(sale.payment.amount, Money(rupiah: 50_000))
        XCTAssertNil(sale.payment.confirmedAt)

        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)
        XCTAssertEqual(cart.id, cartBefore.id, "the draft row keeps its identifier")

        let balance = (try await store.product(id: product.id))?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 3_000))

        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.map(\.kind), [.opening, .sale])
        XCTAssertEqual(movements.last?.quantityDelta, Quantity(thousandths: -2_000))
        XCTAssertEqual(movements.last?.balanceBefore, Quantity(thousandths: 5_000))
        XCTAssertEqual(movements.last?.balanceAfter, Quantity(thousandths: 3_000))
        XCTAssertEqual(movements.last?.sourceReference, sale.reference)

        let loaded = try await store.sale(id: sale.id)
        XCTAssertEqual(loaded, sale)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale_line"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM payment"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_line"), 0)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_draft"), 1)
        await store.close()
    }

    func testSellingAboveTheBalanceLeavesNegativeStock() async throws {
        let (database, store, product) = try await makeStoreWithCart(
            opening: Quantity(thousandths: 1_000),
            quantityThousandths: 3_000
        )

        let sale = try await store.checkout(cashRequest())
        XCTAssertEqual(sale.total, Money(rupiah: 75_000))
        let balance = (try await store.product(id: product.id))?.balance
        XCTAssertEqual(balance, Quantity(thousandths: -2_000))
        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.last?.balanceBefore, Quantity(thousandths: 1_000))
        XCTAssertEqual(movements.last?.balanceAfter, Quantity(thousandths: -2_000))
        await store.close()
        _ = database
    }

    func testZeroTotalSaleSavesWithoutTender() async throws {
        let (database, store, _) = try await makeStoreWithCart(price: 0)
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: nil)
        )

        XCTAssertEqual(sale.total, .zero)
        XCTAssertEqual(sale.payment.amount, .zero)
        XCTAssertNil(sale.payment.method)
        XCTAssertNil(sale.payment.confirmedAt)
        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(
            try connection.scalarInt("SELECT count(*) FROM payment WHERE method IS NULL"),
            1
        )
        await store.close()
    }

    func testZeroTotalRejectsAMethod() async throws {
        let (database, store, _) = try await makeStoreWithCart(price: 0)
        do {
            _ = try await store.checkout(
                CheckoutRequest(checkoutID: UUID(), method: .cash)
            )
            XCTFail("a zero total must be saved without tender")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 1)
        await store.close()
        _ = database
    }

    func testMissingMethodIsRejectedAndKeepsTheCart() async throws {
        let (database, store, product) = try await makeStoreWithCart()
        do {
            _ = try await store.checkout(
                CheckoutRequest(checkoutID: UUID(), method: nil)
            )
            XCTFail("a paid sale needs a method")
        } catch let error as StoreError {
            XCTAssertEqual(error, .paymentMethodRequired)
        }
        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 1)
        let balance = (try await store.product(id: product.id))?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 5_000))
        await store.close()
        _ = database
    }

    func testQRISNeedsManualConfirmation() async throws {
        let (database, store, product) = try await makeStoreWithCart()
        do {
            _ = try await store.checkout(
                CheckoutRequest(checkoutID: UUID(), method: .qris)
            )
            XCTFail("QRIS alone must not settle a sale")
        } catch let error as StoreError {
            XCTAssertEqual(error, .manualConfirmationRequired)
        }
        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 1)
        let balance = (try await store.product(id: product.id))?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 5_000))

        let confirmedAt = Date()
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .qris, confirmedAt: confirmedAt)
        )
        XCTAssertEqual(sale.payment.method, .qris)
        XCTAssertNotNil(sale.payment.confirmedAt)
        await store.close()
        _ = database
    }

    func testRepeatedCheckoutReturnsTheSameSaleWithoutExtraWrites() async throws {
        let (database, store, product) = try await makeStoreWithCart()
        let checkoutID = UUID()
        let first = try await store.checkout(cashRequest(checkoutID))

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
        let balanceBefore = try connection.scalarInt(
            "SELECT quantity_thousandths FROM stock_balance WHERE product_id = '\(product.id.uuidString)'"
        )

        // A retry may carry a different method; the recorded sale still wins.
        let second = try await store.checkout(
            CheckoutRequest(checkoutID: checkoutID, method: .qris, confirmedAt: Date())
        )
        XCTAssertEqual(second, first)
        XCTAssertEqual(try counts(), before)
        XCTAssertEqual(
            try connection.scalarInt(
                "SELECT quantity_thousandths FROM stock_balance WHERE product_id = '\(product.id.uuidString)'"
            ),
            balanceBefore
        )

        connection.close()
        await store.close()

        let reopened = try database.open()
        let third = try await reopened.checkout(cashRequest(checkoutID))
        XCTAssertEqual(third, first)
        let reopenedCart = try await reopened.currentCart()
        XCTAssertTrue(reopenedCart.isEmpty)
        await reopened.close()
    }

    func testParallelCheckoutsWithTheSameUUIDCommitOneSale() async throws {
        let (database, store, _) = try await makeStoreWithCart()
        let checkoutID = UUID()

        let request = cashRequest(checkoutID)
        async let first = store.checkout(request)
        async let second = store.checkout(request)
        let (a, b) = try await (first, second)

        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(a.reference, b.reference)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM stock_movement WHERE kind = 'sale'"), 1)
        await store.close()
    }

    func testReferenceSequenceIncrementsAndStaysUnique() async throws {
        let (database, store, product) = try await makeStoreWithCart()
        let first = try await store.checkout(cashRequest())
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        let second = try await store.checkout(cashRequest())

        XCTAssertTrue(first.reference.hasSuffix("-0001"))
        XCTAssertTrue(second.reference.hasSuffix("-0002"))
        XCTAssertNotEqual(first.reference, second.reference)

        let connection = try database.rawConnection()
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale_counter"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT last_sequence FROM sale_counter"), 2)
        connection.close()
        await store.close()

        // The counter survives a relaunch, so the next reference is unique.
        let reopened = try database.open()
        _ = try await reopened.addToCart(productID: product.id, quantityThousandths: 1_000)
        let third = try await reopened.checkout(cashRequest())
        XCTAssertTrue(third.reference.hasSuffix("-0003"))
        XCTAssertEqual(Set([first.reference, second.reference, third.reference]).count, 3)

        let after = try database.rawConnection()
        defer { after.close() }
        XCTAssertEqual(try after.scalarInt("SELECT count(*) FROM sale"), 3)
        XCTAssertEqual(try after.scalarInt("SELECT count(DISTINCT reference) FROM sale"), 3)
        await reopened.close()
    }

    func testRepeatedCheckoutDoesNotConsumeAReference() async throws {
        let (database, store, _) = try await makeStoreWithCart()
        let checkoutID = UUID()
        _ = try await store.checkout(cashRequest(checkoutID))
        _ = try await store.checkout(cashRequest(checkoutID))

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT last_sequence FROM sale_counter"), 1)
        await store.close()
    }

    func testSaleSnapshotSurvivesProductRenameAndReprice() async throws {
        let (database, store, product) = try await makeStoreWithCart()
        let sale = try await store.checkout(cashRequest())

        var update = ProductDraft(
            id: product.id,
            name: "Kopi Baru",
            baseUnitLabel: "bungkus",
            baseIncrement: .one,
            sellingPriceRupiah: 40_000,
            barcode: nil,
            lastCostRupiah: product.lastCost?.rupiah,
            costSource: product.costSource
        )
        update.id = product.id
        _ = try await store.updateProduct(update)

        let loaded = try await store.sale(id: sale.id)
        XCTAssertEqual(loaded?.lines.first?.productName, "Kopi Bubuk")
        XCTAssertEqual(loaded?.lines.first?.unitPrice, Money(rupiah: 25_000))
        XCTAssertEqual(loaded?.total, Money(rupiah: 50_000))
        await store.close()
        _ = database
    }

    func testFailedWriteRollsBackSaleCounterCartAndStock() async throws {
        let (database, store, product) = try await makeStoreWithCart()
        let connection = try database.rawConnection()
        defer { connection.close() }

        // Seed the next reference so the insert inside checkout collides after
        // the counter update, proving the whole transaction rolls back.
        let shopID = try XCTUnwrap(
            connection.scalarText("SELECT id FROM shop LIMIT 1")
        )
        let dateKey = try Self.businessDateKey()
        try connection.execute("""
            INSERT INTO sale_counter (shop_id, date_key, last_sequence)
            VALUES ('\(shopID)', '\(dateKey)', 5)
            """)
        try connection.execute("""
            INSERT INTO sale (
                id, shop_id, reference, checkout_uuid, occurred_at_ms,
                business_date, subtotal_rupiah, total_rupiah, status
            ) VALUES ('\(UUID().uuidString)', '\(shopID)', 'LR-\(dateKey)-0006',
                      '\(UUID().uuidString)', 1, '\(Self.businessDate())', 1000, 1000, 'paid')
            """)

        do {
            _ = try await store.checkout(cashRequest())
            XCTFail("the colliding reference must fail the transaction")
        } catch let StoreError.sqlite(code, _) {
            XCTAssertEqual(code & 0xFF, 19)
        }

        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 1)
        let balance = (try await store.product(id: product.id))?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 5_000))
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT last_sequence FROM sale_counter"), 5)
        await store.close()
    }

    func testUpgradeFromVersionThreeKeepsCartAndCatalog() async throws {
        let database = try makeTestDatabase()
        let productID = try makeVersionThreeCart(database)

        let store = try database.open()
        let version = try await store.currentSchemaVersion()
        XCTAssertEqual(version, Migration.latestVersion)

        let product = try await store.product(id: productID)
        XCTAssertEqual(product?.name, "Kopi Lama")
        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.first?.productName, "Kopi Lama")
        XCTAssertEqual(cart.total, Money(rupiah: 30_000))

        let sale = try await store.checkout(cashRequest())
        XCTAssertEqual(sale.total, Money(rupiah: 30_000))
        let emptyCart = try await store.currentCart()
        XCTAssertTrue(emptyCart.isEmpty)
        await store.close()
    }
}

private extension SaleStoreTests {
    static func businessDateKey() throws -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Jakarta"))
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: Date())
    }

    static func businessDate() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    /// A schema v3 database with a shop, a product and one cart line.
    func makeVersionThreeCart(_ database: TestDatabase) throws -> UUID {
        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)
        try applyMigrations(connection, upTo: 3)

        let shopID = UUID()
        let productID = UUID()
        let unitID = UUID()
        let cartID = UUID()
        try connection.execute("""
            INSERT INTO shop (id, name, currency_code, time_zone, created_at_ms, updated_at_ms)
            VALUES ('\(shopID.uuidString)', 'Warung Bu Sari', 'IDR', 'Asia/Jakarta', 1, 1)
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
            INSERT INTO stock_balance (product_id, quantity_thousandths, updated_at_ms)
            VALUES ('\(productID.uuidString)', 0, 1)
            """)
        try connection.execute("""
            INSERT INTO cart_draft (id, shop_id, created_at_ms, updated_at_ms)
            VALUES ('\(cartID.uuidString)', '\(shopID.uuidString)', 1, 1)
            """)
        try connection.execute("""
            INSERT INTO cart_line (
                id, cart_id, product_id, product_unit_id, quantity_thousandths,
                unit_price_rupiah, position, created_at_ms, updated_at_ms
            ) VALUES ('\(UUID().uuidString)', '\(cartID.uuidString)',
                      '\(productID.uuidString)', '\(unitID.uuidString)',
                      2000, 15000, 0, 1, 1)
            """)
        return productID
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
