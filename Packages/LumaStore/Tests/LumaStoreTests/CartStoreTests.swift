import XCTest
import LumaDomain
@testable import LumaStore

final class CartStoreTests: XCTestCase {
    /// Shop plus one sellable product, the state every cart write needs.
    private func makeStoreWithProduct(
        price: Int64 = 25_000,
        increment: Quantity = .one,
        unitLabel: String = "bungkus",
        opening: Quantity? = nil
    ) async throws -> (TestDatabase, LumaStore, Product) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: unitLabel,
                baseIncrement: increment,
                sellingPriceRupiah: price,
                openingQuantity: opening
            )
        )
        return (database, store, product)
    }

    func testAddsLineWithSnapshotPriceAndTotal() async throws {
        let (database, store, product) = try await makeStoreWithProduct()

        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )

        XCTAssertEqual(cart.lines.count, 1)
        let line = try XCTUnwrap(cart.lines.first)
        XCTAssertEqual(line.productName, "Kopi Bubuk")
        XCTAssertEqual(line.unitLabel, "bungkus")
        XCTAssertEqual(line.quantity, Quantity(thousandths: 2_000))
        XCTAssertEqual(line.unitPrice, Money(rupiah: 25_000))
        XCTAssertEqual(line.lineGross, Money(rupiah: 50_000))
        XCTAssertEqual(line.increment, .one)
        XCTAssertFalse(line.isProductArchived)
        XCTAssertEqual(cart.subtotal, Money(rupiah: 50_000))
        XCTAssertEqual(cart.total, cart.subtotal)
        XCTAssertFalse(cart.isEmpty)

        await store.close()
        _ = database
    }

    func testRepeatedProductMergesIntoOneLine() async throws {
        let (database, store, product) = try await makeStoreWithProduct()

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        let cart = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)

        XCTAssertEqual(cart.lines.count, 1, "same product and unit must merge")
        XCTAssertEqual(cart.lines.first?.quantity, Quantity(thousandths: 3_000))
        XCTAssertEqual(cart.lines.first?.lineGross, Money(rupiah: 75_000))

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_draft"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_line"), 1)
        await store.close()
    }

    func testCartSurvivesCloseAndReopen() async throws {
        let (database, store, product) = try await makeStoreWithProduct()
        let first = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 3_000
        )
        await store.close()

        let reopened = try database.open()
        let restored = try await reopened.currentCart()
        XCTAssertEqual(restored.id, first.id)
        XCTAssertEqual(restored.lines, first.lines)
        XCTAssertEqual(restored.subtotal, Money(rupiah: 75_000))
        XCTAssertEqual(restored.total, restored.subtotal)
        await reopened.close()
    }

    func testPriceChangeAfterAddKeepsTheSnapshot() async throws {
        let (database, store, product) = try await makeStoreWithProduct(price: 25_000)
        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )
        XCTAssertEqual(cart.subtotal, Money(rupiah: 50_000))

        var update = ProductDraft(
            id: product.id,
            name: product.name,
            category: product.category,
            baseUnitLabel: product.baseUnitLabel,
            baseIncrement: product.baseIncrement,
            sellingPriceRupiah: 40_000,
            barcode: nil,
            lastCostRupiah: product.lastCost?.rupiah,
            costSource: product.costSource
        )
        update.id = product.id
        _ = try await store.updateProduct(update)

        let after = try await store.currentCart()
        XCTAssertEqual(after.lines.first?.unitPrice, Money(rupiah: 25_000))
        XCTAssertEqual(after.lines.first?.lineGross, Money(rupiah: 50_000))
        XCTAssertEqual(after.total, Money(rupiah: 50_000))
        await store.close()
        _ = database
    }

    func testQuantityRules() async throws {
        let (database, store, product) = try await makeStoreWithProduct()
        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )
        let lineID = try XCTUnwrap(cart.lines.first?.id)

        let updated = try await store.setCartLineQuantity(
            lineID: lineID,
            quantityThousandths: 5_000
        )
        XCTAssertEqual(updated.lines.first?.quantity, Quantity(thousandths: 5_000))
        XCTAssertEqual(updated.total, Money(rupiah: 125_000))

        await assertInvalidQuantity(store, lineID: lineID, thousandths: 0)
        await assertInvalidQuantity(store, lineID: lineID, thousandths: -1_000)
        await assertInvalidQuantity(store, lineID: lineID, thousandths: 500)
        await assertInvalidQuantity(
            store,
            lineID: lineID,
            thousandths: Quantity.maximumMagnitude + 1_000
        )

        let unchanged = try await store.currentCart()
        XCTAssertEqual(unchanged.lines.first?.quantity, Quantity(thousandths: 5_000))
        await store.close()
        _ = database
    }

    func testFractionalIncrementIsEnforced() async throws {
        let (database, store, product) = try await makeStoreWithProduct(
            price: 10_000,
            increment: Quantity(thousandths: 250),
            unitLabel: "kg"
        )

        do {
            _ = try await store.addToCart(productID: product.id, quantityThousandths: 300)
            XCTFail("a quantity off the base increment must be rejected")
        } catch let error as StoreError {
            guard case .invalidValue(let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(message, "Kuantitas harus kelipatan 0,25 kg.")
        }

        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 750
        )
        XCTAssertEqual(cart.lines.first?.quantity, Quantity(thousandths: 750))
        XCTAssertEqual(cart.total, Money(rupiah: 7_500))
        await store.close()
        _ = database
    }

    func testRemoveLineLeavesEmptyCart() async throws {
        let (database, store, product) = try await makeStoreWithProduct()
        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 1_000
        )
        let lineID = try XCTUnwrap(cart.lines.first?.id)

        let removed = try await store.removeCartLine(lineID: lineID)
        XCTAssertTrue(removed.isEmpty)
        XCTAssertEqual(removed.subtotal, .zero)
        XCTAssertEqual(removed.total, .zero)
        XCTAssertEqual(removed.id, cart.id, "the draft identifier stays stable")

        do {
            _ = try await store.removeCartLine(lineID: lineID)
            XCTFail("removing a missing line must fail")
        } catch let error as StoreError {
            XCTAssertEqual(error, .cartLineNotFound)
        }
        await store.close()
        _ = database
    }

    func testClearKeepsTheDraftIdentifier() async throws {
        let (database, store, product) = try await makeStoreWithProduct()
        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )

        let cleared = try await store.clearCart()
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertEqual(cleared.id, cart.id)

        let again = try await store.clearCart()
        XCTAssertEqual(again.id, cart.id)
        await store.close()
        _ = database
    }

    func testArchivedProductLineStaysReadableAndRemovable() async throws {
        let (database, store, product) = try await makeStoreWithProduct()
        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )
        let lineID = try XCTUnwrap(cart.lines.first?.id)
        try await store.archiveProduct(id: product.id)

        let archived = try await store.currentCart()
        XCTAssertEqual(archived.lines.first?.productName, "Kopi Bubuk")
        XCTAssertTrue(try XCTUnwrap(archived.lines.first).isProductArchived)
        XCTAssertEqual(archived.total, Money(rupiah: 50_000))

        do {
            _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
            XCTFail("an archived product cannot be added to a new sale")
        } catch let error as StoreError {
            XCTAssertEqual(error, .productNotSellable)
        }

        let removed = try await store.removeCartLine(lineID: lineID)
        XCTAssertTrue(removed.isEmpty)
        await store.close()
        _ = database
    }

    func testCartDoesNotTouchStock() async throws {
        let (database, store, product) = try await makeStoreWithProduct(
            opening: Quantity(thousandths: 5_000)
        )

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 9_000)

        let reloaded = try await store.product(id: product.id)
        XCTAssertEqual(reloaded?.balance, Quantity(thousandths: 5_000))
        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.count, 1, "only the opening movement exists")

        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.first?.balance, Quantity(thousandths: 5_000))
        await store.close()
        _ = database
    }

    func testSellingBelowTheRecordedBalanceIsNotBlocked() async throws {
        let (database, store, product) = try await makeStoreWithProduct(
            opening: Quantity(thousandths: 1_000)
        )

        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 3_000
        )
        XCTAssertEqual(cart.total, Money(rupiah: 75_000))
        XCTAssertEqual(cart.lines.first?.balance, Quantity(thousandths: 1_000))
        await store.close()
        _ = database
    }

    func testEmptyCartNeedsNoDraftRow() async throws {
        let (database, store, _) = try await makeStoreWithProduct()

        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)
        XCTAssertEqual(cart.total, .zero)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_draft"), 0)
        await store.close()
    }

    func testCartNeedsAShop() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        do {
            _ = try await store.addToCart(productID: UUID(), quantityThousandths: 1_000)
            XCTFail("the shop profile must exist first")
        } catch let error as StoreError {
            XCTAssertEqual(error, .shopNotConfigured)
        }
        await store.close()
    }

    func testUnknownProductIsReported() async throws {
        let (database, store, _) = try await makeStoreWithProduct()
        do {
            _ = try await store.addToCart(productID: UUID(), quantityThousandths: 1_000)
            XCTFail("an unknown product must be reported")
        } catch let error as StoreError {
            XCTAssertEqual(error, .productNotFound)
        }
        await store.close()
        _ = database
    }

    func testUpgradeFromVersionTwoKeepsCatalogAndStartsEmptyCart() async throws {
        let database = try makeTestDatabase()
        let productID = try makeVersionTwoCatalog(database)

        let store = try database.open()
        let version = try await store.currentSchemaVersion()
        XCTAssertEqual(version, Migration.latestVersion)

        let product = try await store.product(id: productID)
        XCTAssertEqual(product?.name, "Kopi Lama")
        XCTAssertEqual(product?.sellingPrice, Money(rupiah: 15_000))

        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)

        let added = try await store.addToCart(
            productID: productID,
            quantityThousandths: 2_000
        )
        XCTAssertEqual(added.total, Money(rupiah: 30_000))
        await store.close()
    }
}

private extension CartStoreTests {
    func assertInvalidQuantity(
        _ store: LumaStore,
        lineID: UUID,
        thousandths: Int64,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await store.setCartLineQuantity(
                lineID: lineID,
                quantityThousandths: thousandths
            )
            XCTFail("quantity \(thousandths) must be rejected", file: file, line: line)
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                XCTFail("unexpected error \(error)", file: file, line: line)
                return
            }
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }

    /// Builds a schema v2 database that already holds a shop, a product and its
    /// base unit, the way an install from LR-2.1 would look.
    func makeVersionTwoCatalog(_ database: TestDatabase) throws -> UUID {
        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)
        try applyMigrations(connection, upTo: 2)

        let shopID = UUID()
        let productID = UUID()
        let unitID = UUID()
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
