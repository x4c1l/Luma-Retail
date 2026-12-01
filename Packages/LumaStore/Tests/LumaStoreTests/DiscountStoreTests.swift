import XCTest
import LumaDomain
@testable import LumaStore

/// SAL-02/SAL-03 end to end: discount selection, allocation, PPN and the
/// review step when a price or the shop setting changes under an open cart.
final class DiscountStoreTests: XCTestCase {
    /// Shop with PPN on and one sellable product, priced by the caller.
    private func makeStore(
        ppnRateBasisPoints: Int = 1_100,
        price: Int64 = 10_000,
        name: String = "Kopi Bubuk"
    ) async throws -> (TestDatabase, LumaStore, Product) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(
            try Shop(
                name: "Warung Bu Sari",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: ppnRateBasisPoints > 0,
                ppnRateBasisPoints: ppnRateBasisPoints
            )
        )
        let product = try await store.createProduct(
            ProductDraft(
                name: name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price
            )
        )
        return (database, store, product)
    }

    private func money(_ rupiah: Int64) -> Money { Money(rupiah: rupiah) }

    /// The LR-3.2 finding fixture: one product at Rp10.000 per bungkus plus an
    /// alternative `dus` of 40 bungkus at Rp380.000.
    private func makeStoreWithBox(
        price: Int64 = 10_000,
        boxPrice: Int64 = 380_000
    ) async throws -> (TestDatabase, LumaStore, Product, ProductUnit) {
        let (database, store, product) = try await makeStore(
            ppnRateBasisPoints: 0,
            price: price
        )
        let box = try await store.createUnit(
            UnitDraft(
                productID: product.id,
                label: "dus",
                factor: Quantity(thousandths: 40_000),
                sellingPriceRupiah: boxPrice
            )
        )
        return (database, store, product, box)
    }

    // MARK: - The worked fixture, through the store

    func testTenPercentDiscountAndElevenPercentPPNPriceTheCart() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)

        let cart = try await store.setCartDiscount(.percent(basisPoints: 1_000))

        XCTAssertEqual(cart.subtotal, money(10_000))
        XCTAssertEqual(cart.discount, .percent(basisPoints: 1_000))
        XCTAssertEqual(cart.discountAmount, money(1_000))
        XCTAssertEqual(cart.taxBase, money(9_000))
        XCTAssertEqual(cart.taxAmount, money(990))
        XCTAssertEqual(cart.total, money(9_990))
        XCTAssertEqual(cart.lines.first?.allocatedDiscount, money(1_000))

        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.subtotal, money(10_000))
        XCTAssertEqual(sale.discount, .percent(basisPoints: 1_000))
        XCTAssertEqual(sale.discountAmount, money(1_000))
        XCTAssertEqual(sale.taxRateBasisPoints, 1_100)
        XCTAssertEqual(sale.taxBase, money(9_000))
        XCTAssertEqual(sale.taxAmount, money(990))
        XCTAssertEqual(sale.total, money(9_990))
        XCTAssertEqual(sale.payment.amount, money(9_990))
        await store.close()
        _ = database
    }

    func testFixedAmountAndPercentOfTheSameValueGiveTheSameTotal() async throws {
        let (databaseA, storeA, productA) = try await makeStore()
        _ = try await storeA.addToCart(productID: productA.id, quantityThousandths: 1_000)
        let byPercent = try await storeA.setCartDiscount(.percent(basisPoints: 1_000))

        let (databaseB, storeB, productB) = try await makeStore()
        _ = try await storeB.addToCart(productID: productB.id, quantityThousandths: 1_000)
        let byAmount = try await storeB.setCartDiscount(.amount(money(1_000)))

        XCTAssertEqual(byPercent.discountAmount, byAmount.discountAmount)
        XCTAssertEqual(byPercent.total, byAmount.total)
        await storeA.close()
        await storeB.close()
        _ = databaseA
        _ = databaseB
    }

    func testHundredPercentDiscountSavesAZeroSaleWithoutAMethod() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        let cart = try await store.setCartDiscount(
            .percent(basisPoints: Discount.maximumBasisPoints)
        )
        XCTAssertEqual(cart.discountAmount, money(10_000))
        XCTAssertEqual(cart.taxBase, .zero)
        XCTAssertEqual(cart.taxAmount, .zero)
        XCTAssertEqual(cart.total, .zero)

        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: nil)
        )
        XCTAssertEqual(sale.total, .zero)
        XCTAssertEqual(sale.discountAmount, money(10_000))
        XCTAssertEqual(sale.taxBase, .zero)
        XCTAssertEqual(sale.taxAmount, .zero)
        XCTAssertNil(sale.payment.method)
        XCTAssertEqual(sale.payment.amount, .zero)

        let after = try await store.currentCart()
        XCTAssertTrue(after.isEmpty)
        XCTAssertEqual(after.discount, .none)
        await store.close()
        _ = database
    }

    func testAllocationAcrossLinesIsProportionalAndExact() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(
            try Shop(
                name: "Warung Bu Sari",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: true,
                ppnRateBasisPoints: 1_100
            )
        )
        let coffee = try await store.createProduct(
            ProductDraft(name: "Kopi", baseUnitLabel: "bungkus", sellingPriceRupiah: 6_000)
        )
        let tea = try await store.createProduct(
            ProductDraft(name: "Teh", baseUnitLabel: "bungkus", sellingPriceRupiah: 4_000)
        )
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 1_000)
        _ = try await store.addToCart(productID: tea.id, quantityThousandths: 1_000)

        let cart = try await store.setCartDiscount(.percent(basisPoints: 1_000))

        XCTAssertEqual(cart.subtotal, money(10_000))
        XCTAssertEqual(cart.lines.map(\.allocatedDiscount), [money(600), money(400)])
        XCTAssertEqual(
            cart.lines.reduce(Int64(0)) { $0 + $1.allocatedDiscount.rupiah },
            cart.discountAmount.rupiah
        )
        await store.close()
    }

    // MARK: - Choice rules and validation

    func testChoosingASecondTypeReplacesTheFirst() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)

        _ = try await store.setCartDiscount(.percent(basisPoints: 2_000))
        let replaced = try await store.setCartDiscount(.amount(money(500)))
        XCTAssertEqual(replaced.discount, .amount(money(500)))
        XCTAssertEqual(replaced.discountAmount, money(500))

        let cleared = try await store.setCartDiscount(.none)
        XCTAssertEqual(cleared.discount, .none)
        XCTAssertEqual(cleared.discountAmount, .zero)
        XCTAssertEqual(cleared.total, money(11_100))

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(
            try connection.scalarInt("SELECT count(*) FROM cart_draft"),
            1,
            "a selection replaces the row columns, it never adds a row"
        )
        await store.close()
    }

    func testImpossibleDiscountsAreRejectedAndLeaveTheCartUntouched() async throws {
        let (_, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)

        do {
            _ = try await store.setCartDiscount(.amount(money(10_001)))
            XCTFail("an amount above the subtotal must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .invalidValue("Diskon tidak boleh melebihi subtotal."))
        }

        do {
            _ = try await store.setCartDiscount(.percent(basisPoints: 10_001))
            XCTFail("a percentage above 100 must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .invalidValue("Diskon persen harus antara 0 dan 100."))
        }

        let cart = try await store.currentCart()
        XCTAssertEqual(cart.discount, .none)
        XCTAssertEqual(cart.total, money(11_100))
        await store.close()
    }

    func testEmptyTextSelectionMeansNoDiscount() async throws {
        let (_, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        let cart = try await store.setCartDiscount(.none)
        XCTAssertEqual(cart.discount, .none)
        XCTAssertEqual(cart.discountAmount, .zero)
        XCTAssertEqual(cart.total, money(11_100))
        await store.close()
    }

    func testAFixedDiscountThatNoLongerFitsIsDroppedWithItsLine() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let coffee = try await store.createProduct(
            ProductDraft(name: "Kopi", baseUnitLabel: "bungkus", sellingPriceRupiah: 10_000)
        )
        let tea = try await store.createProduct(
            ProductDraft(name: "Teh", baseUnitLabel: "bungkus", sellingPriceRupiah: 5_000)
        )
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 1_000)
        let cart = try await store.addToCart(productID: tea.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.amount(money(14_000)))

        let coffeeLine = try XCTUnwrap(cart.lines.first)
        let after = try await store.removeCartLine(lineID: coffeeLine.id)

        XCTAssertEqual(after.subtotal, money(5_000))
        XCTAssertEqual(after.discount, .none)
        XCTAssertEqual(after.discountAmount, .zero)
        XCTAssertEqual(after.total, money(5_000))
        await store.close()
    }

    func testPercentageDiscountSurvivesALineRemoval() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let coffee = try await store.createProduct(
            ProductDraft(name: "Kopi", baseUnitLabel: "bungkus", sellingPriceRupiah: 10_000)
        )
        let tea = try await store.createProduct(
            ProductDraft(name: "Teh", baseUnitLabel: "bungkus", sellingPriceRupiah: 5_000)
        )
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 1_000)
        let cart = try await store.addToCart(productID: tea.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))

        let coffeeLine = try XCTUnwrap(cart.lines.first)
        let after = try await store.removeCartLine(lineID: coffeeLine.id)

        XCTAssertEqual(after.discount, .percent(basisPoints: 1_000))
        XCTAssertEqual(after.discountAmount, money(500))
        XCTAssertEqual(after.total, money(4_500))
        await store.close()
    }

    // MARK: - A setting change under an open cart

    func testAPriceChangeAsksForReviewAndBlocksCheckoutUntilConfirmed() async throws {
        let (database, store, product) = try await makeStore(ppnRateBasisPoints: 0, price: 10_000)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))

        _ = try await store.updateProduct(
            ProductDraft(
                id: product.id,
                name: product.name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 12_000
            )
        )

        let pending = try await store.currentCart()
        XCTAssertEqual(pending.review.repricedLineNames, ["Kopi Bubuk"])
        XCTAssertFalse(pending.review.taxChanged)
        XCTAssertEqual(pending.total, money(9_000), "the paid total must not move on its own")
        XCTAssertEqual(pending.lines.first?.unitPrice, money(10_000))

        do {
            _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))
            XCTFail("an unconfirmed repricing must not be posted")
        } catch let error as StoreError {
            XCTAssertEqual(error, .pricingReviewPending)
        }

        let confirmed = try await store.confirmCartPricing()
        XCTAssertFalse(confirmed.review.needsReview)
        XCTAssertEqual(confirmed.lines.first?.unitPrice, money(12_000))
        XCTAssertEqual(confirmed.subtotal, money(12_000))
        XCTAssertEqual(confirmed.discountAmount, money(1_200))
        XCTAssertEqual(confirmed.total, money(10_800))
        await store.close()
        _ = database
    }

    func testATaxSettingChangeAsksForReviewAndKeepsTheOldTotal() async throws {
        let (database, store, product) = try await makeStore(ppnRateBasisPoints: 0, price: 10_000)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        let unpriced = try await store.currentCart()
        XCTAssertEqual(unpriced.total, money(10_000))

        let loadedShop = try await store.loadShop()
        let existing = try XCTUnwrap(loadedShop)
        try await store.saveShop(
            try Shop(
                id: existing.id,
                name: "Warung Bu Sari",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: true,
                ppnRateBasisPoints: 1_100
            )
        )

        let pending = try await store.currentCart()
        XCTAssertTrue(pending.review.taxChanged)
        XCTAssertEqual(pending.taxRateBasisPoints, 0)
        XCTAssertEqual(pending.total, money(10_000))

        let confirmed = try await store.confirmCartPricing()
        XCTAssertFalse(confirmed.review.needsReview)
        XCTAssertEqual(confirmed.taxRateBasisPoints, 1_100)
        XCTAssertEqual(confirmed.taxAmount, money(1_100))
        XCTAssertEqual(confirmed.total, money(11_100))

        // The new cart after the sale uses the setting in force at that time.
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.taxRateBasisPoints, 1_100)
        XCTAssertEqual(sale.total, money(11_100))
        await store.close()
        _ = database
    }

    func testAnEmptyReusedCartTakesTheCurrentTaxSetting() async throws {
        let (database, store, product) = try await makeStore(ppnRateBasisPoints: 0, price: 10_000)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.clearCart()

        let loadedShop = try await store.loadShop()
        let existing = try XCTUnwrap(loadedShop)
        try await store.saveShop(
            try Shop(
                id: existing.id,
                name: "Warung Bu Sari",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: true,
                ppnRateBasisPoints: 1_100
            )
        )

        let cart = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 1_000
        )
        XCTAssertFalse(cart.review.needsReview, "an empty cart holds no price to review")
        XCTAssertEqual(cart.taxRateBasisPoints, 1_100)
        XCTAssertEqual(cart.total, money(11_100))
        await store.close()
        _ = database
    }

    func testAChangedSettingNeverRewritesAStoredReceipt() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )

        let loadedShop = try await store.loadShop()
        let existing = try XCTUnwrap(loadedShop)
        try await store.saveShop(
            try Shop(
                id: existing.id,
                name: "Warung Bu Sari",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: false,
                ppnRateBasisPoints: 0
            )
        )

        let reloaded = try await store.sale(id: sale.id)
        let stored = try XCTUnwrap(reloaded)
        XCTAssertEqual(stored.taxRateBasisPoints, 1_100)
        XCTAssertEqual(stored.taxAmount, money(990))
        XCTAssertEqual(stored.total, money(9_990))
        XCTAssertEqual(stored.payment.amount, money(9_990))
        await store.close()
        _ = database
    }

    // MARK: - QA D1 and F2

    func testShrinkingTheCartDropsAnAmountDiscountThatNoLongerFits() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        let discounted = try await store.setCartDiscount(.amount(money(19_000)))
        // Rp20.000 − Rp19.000 base, plus 11% PPN on the base.
        XCTAssertEqual(discounted.total, money(1_110))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        // One step down leaves a Rp10.000 subtotal; the Rp19.000 discount can
        // no longer be paid. The line change must stay readable, so the
        // selection is dropped in the same transaction instead of leaving the
        // whole cart throwing on every read.
        let cart = try await store.setCartLineQuantity(
            lineID: lineID,
            quantityThousandths: 1_000
        )
        XCTAssertEqual(cart.subtotal, money(10_000))
        XCTAssertEqual(cart.discount, .none)
        XCTAssertEqual(cart.discountAmount, .zero)
        XCTAssertEqual(cart.total, money(11_100))

        // The cart is payable again, and a new discount can be set.
        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.total, money(9_990))
        await store.close()
        _ = database
    }

    func testAPercentageDiscountSurvivesAShrinkingCart() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        let discounted = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        let cart = try await store.setCartLineQuantity(
            lineID: lineID,
            quantityThousandths: 1_000
        )
        XCTAssertEqual(cart.discount, .percent(basisPoints: 1_000))
        XCTAssertEqual(cart.discountAmount, money(1_000))
        XCTAssertEqual(cart.total, money(9_990))
        await store.close()
        _ = database
    }

    /// LR-3.1 QA F2: the sale side of the total guard, not only the payment.
    func testSaleTotalUpdateCannotDisagreeWithTheSettledAmount() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)

        do {
            try connection.execute(
                "UPDATE sale SET total_rupiah = 12345 WHERE id = '\(sale.id.uuidString)'"
            )
            XCTFail("a sale total other than the settled amount must be rejected")
        } catch let error as StoreError {
            guard case .sqlite(_, let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(
                message.contains("sale total must equal payment amount"),
                "unexpected message \(message)"
            )
        }

        // The stored pair still agrees, and a matching rewrite is accepted.
        let total = try connection.scalarInt("SELECT total_rupiah FROM sale")
        let amount = try connection.scalarInt("SELECT amount_rupiah FROM payment")
        XCTAssertEqual(total, amount)
        try connection.execute(
            "UPDATE sale SET total_rupiah = total_rupiah WHERE id = '\(sale.id.uuidString)'"
        )
    }

    // MARK: - Migration v6

    func testUpgradeFromVersionFiveAddsZeroDiscountAndTaxOff() async throws {
        let database = try makeTestDatabase()
        let saleID = try makeVersionFiveSale(database)

        let store = try database.open()
        let version = try await store.currentSchemaVersion()
        XCTAssertEqual(version, Migration.latestVersion)
        // The v5 sale gained the v6 discount/PPN columns and then every later
        // migration up to the current latest; v9 adds nothing to `sale` itself.
        XCTAssertEqual(version, 9)

        let storedSale = try await store.sale(id: saleID)
        let migrated = try XCTUnwrap(storedSale)
        XCTAssertEqual(migrated.discount, .none)
        XCTAssertEqual(migrated.discountAmount, .zero)
        XCTAssertEqual(migrated.taxRateBasisPoints, 0)
        XCTAssertEqual(migrated.taxBase, money(30_000))
        XCTAssertEqual(migrated.taxAmount, .zero)
        XCTAssertEqual(migrated.total, money(30_000))
        XCTAssertEqual(migrated.lines.first?.allocatedDiscount, .zero)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarText("PRAGMA integrity_check") ?? "", "ok")
        XCTAssertEqual(
            try connection.scalarInt("SELECT tax_base_rupiah FROM sale"),
            30_000
        )
        await store.close()
    }

    func testPaymentAmountCheckRejectsAMismatch() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)
        // `sale_id` is unique, so the guard is exercised by rewriting the row.
        try connection.execute("DELETE FROM payment")

        do {
            try connection.execute("""
                INSERT INTO payment (id, sale_id, method, amount_rupiah, occurred_at_ms)
                VALUES ('\(UUID().uuidString)', '\(sale.id.uuidString)', 'cash', 10000, 1)
                """)
            XCTFail("a payment other than the sale total must be rejected")
        } catch let error as StoreError {
            guard case .sqlite(_, let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(
                message.contains("payment amount must equal sale total"),
                "unexpected message \(message)"
            )
        }

        // The settled amount itself is accepted, then a rewrite is refused.
        try connection.execute("""
            INSERT INTO payment (id, sale_id, method, amount_rupiah, occurred_at_ms)
            VALUES ('\(UUID().uuidString)', '\(sale.id.uuidString)', 'cash', 9990, 1)
            """)

        do {
            try connection.execute("UPDATE payment SET amount_rupiah = 1")
            XCTFail("a rewrite of the settled amount must be rejected")
        } catch {
            // Expected: the same guard covers an update.
        }
    }

    func testSchemaKeepsIntegrityCheckCleanAfterASale() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.amount(money(2_500)))
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarText("PRAGMA integrity_check") ?? "", "ok")
        XCTAssertEqual(
            try connection.scalarInt("SELECT discount_amount_rupiah FROM sale"),
            2_500
        )
        XCTAssertEqual(
            try connection.scalarInt("SELECT tax_amount_rupiah FROM sale"),
            825
        )
    }
    // MARK: - S1: reporting a dropped nominal discount (LR-3.1 QA)

    /// The repro from the LR-3.1 checkpoint: Rp10.000 x2, a Rp19.000 fixed
    /// discount, then one step down. The quantity still commits and the
    /// discount is still dropped, and the caller now learns it happened.
    func testShrinkingPastANominalDiscountIsReportedToTheCaller() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        let discounted = try await store.setCartDiscount(.amount(money(19_000)))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        let cart = try await store.setCartLineQuantity(
            lineID: lineID,
            quantityThousandths: 1_000
        )

        XCTAssertTrue(cart.discountDropped)
        XCTAssertEqual(cart.lines.first?.quantity, Quantity(thousandths: 1_000))
        XCTAssertEqual(cart.discount, .none)
        XCTAssertEqual(cart.discountAmount, .zero)
        XCTAssertEqual(cart.subtotal, money(10_000))
        XCTAssertEqual(cart.total, money(11_100))
        await store.close()
        _ = database
    }

    /// The flag is a one-shot signal on the returned draft, not stored state:
    /// a plain read of the same cart reports nothing.
    func testAReadNeverReportsADroppedDiscount() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        let discounted = try await store.setCartDiscount(.amount(money(19_000)))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)
        _ = try await store.setCartLineQuantity(lineID: lineID, quantityThousandths: 1_000)

        let reread = try await store.currentCart()
        XCTAssertEqual(reread.discount, .none)
        XCTAssertFalse(reread.discountDropped)
        await store.close()
        _ = database
    }

    /// A percentage discount always fits, so shrinking the cart must not raise
    /// the notice even though the total changes.
    func testAPercentageDiscountIsNeverReportedAsDropped() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        let discounted = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        let cart = try await store.setCartLineQuantity(
            lineID: lineID,
            quantityThousandths: 1_000
        )

        XCTAssertFalse(cart.discountDropped)
        XCTAssertEqual(cart.discount, .percent(basisPoints: 1_000))
        XCTAssertEqual(cart.total, money(9_990))
        await store.close()
        _ = database
    }

    /// A change that still fits the fixed discount, and a cart with no
    /// discount at all, both report nothing.
    func testAQuantityChangeThatKeepsTheDiscountReportsNothing() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 3_000)
        let discounted = try await store.setCartDiscount(.amount(money(15_000)))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        // Rp30.000 down to Rp20.000 still covers a Rp15.000 discount.
        let kept = try await store.setCartLineQuantity(
            lineID: lineID,
            quantityThousandths: 2_000
        )
        XCTAssertFalse(kept.discountDropped)
        XCTAssertEqual(kept.discount, .amount(money(15_000)))
        XCTAssertEqual(kept.total, money(5_550))

        // No discount at all: a shrink cannot drop one.
        let (plainDatabase, plainStore, plainProduct) = try await makeStore()
        _ = try await plainStore.addToCart(
            productID: plainProduct.id,
            quantityThousandths: 2_000
        )
        let plain = try await plainStore.currentCart()
        let plainLineID = try XCTUnwrap(plain.lines.first?.id)
        let shrunk = try await plainStore.setCartLineQuantity(
            lineID: plainLineID,
            quantityThousandths: 1_000
        )
        XCTAssertFalse(shrunk.discountDropped)
        XCTAssertEqual(shrunk.discount, .none)
        await plainStore.close()
        await store.close()
        _ = plainDatabase
        _ = database
    }

    // MARK: - S1 for a unit switch: the LR-3.2 finding (LR-3.4 commit 1)

    /// The fixture the LR-3.2 audit used: Rp10.000 per bungkus, a Rp400.000
    /// nominal discount, then the line moves to one dus at Rp380.000.
    ///
    /// Before this commit the switch dropped the discount in silence; the
    /// cashier saw a smaller total with no explanation.
    func testAUnitSwitchThatDropsTheDiscountIsReported() async throws {
        let (database, store, product, box) = try await makeStoreWithBox()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 40_000)
        let discounted = try await store.setCartDiscount(.amount(money(400_000)))
        XCTAssertEqual(discounted.subtotal, money(400_000))
        XCTAssertEqual(discounted.discountAmount, money(400_000))
        XCTAssertEqual(discounted.total, .zero)
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        let switched = try await store.setCartLineUnit(lineID: lineID, unitID: box.id)

        XCTAssertTrue(switched.discountDropped)
        XCTAssertEqual(switched.discount, .none)
        XCTAssertEqual(switched.discountAmount, .zero)
        XCTAssertEqual(switched.subtotal, money(380_000))
        XCTAssertEqual(switched.total, money(380_000))
        XCTAssertEqual(switched.lines.first?.unitLabel, "dus")
        XCTAssertEqual(switched.lines.first?.quantity, Quantity(thousandths: 1_000))
        await store.close()
        _ = database
    }

    /// A switch that still fits the nominal discount, and a switch to the unit
    /// the line already has, both report nothing and keep the selection.
    func testAUnitSwitchThatKeepsTheDiscountReportsNothing() async throws {
        let (database, store, product, box) = try await makeStoreWithBox()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 80_000)
        let discounted = try await store.setCartDiscount(.amount(money(100_000)))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        // Rp800.000 down to 2 dus at Rp380.000 = Rp760.000, still above Rp100.000.
        let kept = try await store.setCartLineUnit(lineID: lineID, unitID: box.id)
        XCTAssertFalse(kept.discountDropped)
        XCTAssertEqual(kept.discount, .amount(money(100_000)))
        XCTAssertEqual(kept.subtotal, money(760_000))
        XCTAssertEqual(kept.total, money(660_000))

        // Choosing the unit the line already has is not a change at all.
        let unchanged = try await store.setCartLineUnit(lineID: lineID, unitID: box.id)
        XCTAssertFalse(unchanged.discountDropped)
        XCTAssertEqual(unchanged.discount, .amount(money(100_000)))
        XCTAssertEqual(unchanged.subtotal, money(760_000))
        await store.close()
        _ = database
    }

    /// Like a quantity change, the flag is a one-shot signal on the returned
    /// draft. A plain read afterwards reports nothing, even though the discount
    /// is gone.
    func testTheUnitSwitchNoticeIsGoneOnTheNextRead() async throws {
        let (database, store, product, box) = try await makeStoreWithBox()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 40_000)
        let discounted = try await store.setCartDiscount(.amount(money(400_000)))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)
        let switched = try await store.setCartLineUnit(lineID: lineID, unitID: box.id)
        XCTAssertTrue(switched.discountDropped)

        let reread = try await store.currentCart()
        XCTAssertFalse(reread.discountDropped)
        XCTAssertEqual(reread.discount, .none)
        XCTAssertEqual(reread.subtotal, money(380_000))
        await store.close()
        _ = database
    }

    // MARK: - Audit notes from LR-3.1

    /// The exact-boundary case from the LR-3.1 QA probe, now permanent: a
    /// nominal discount equal to the new subtotal still fits, so it survives and
    /// nothing is reported to the cashier.
    func testAnAmountDiscountEqualToTheSubtotalSurvivesAQuantityDrop() async throws {
        let (database, store, product) = try await makeStore(ppnRateBasisPoints: 0)
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        let discounted = try await store.setCartDiscount(.amount(money(10_000)))
        let lineID = try XCTUnwrap(discounted.lines.first?.id)

        // Rp20.000 down to Rp10.000, and the discount is exactly Rp10.000.
        let kept = try await store.setCartLineQuantity(
            lineID: lineID,
            quantityThousandths: 1_000
        )
        XCTAssertEqual(kept.subtotal, money(10_000))
        XCTAssertEqual(kept.discount, .amount(money(10_000)))
        XCTAssertEqual(kept.total, .zero)
        XCTAssertFalse(kept.discountDropped)

        let reread = try await store.currentCart()
        XCTAssertEqual(reread.discount, .amount(money(10_000)))
        await store.close()
        _ = database
    }

    /// A v6 database upgraded to v7 keeps its sale and gains the sale-side
    /// trigger, so a later total rewrite cannot desynchronize the pair.
    ///
    /// The migration lands on v7 with exactly three triggers; opening the store
    /// afterwards completes v8, which is why the final version is also asserted.
    func testUpgradeFromVersionSixAddsTheSaleSideTriggerAndKeepsTheSale() async throws {
        let database = try makeTestDatabase()
        let saleID = try makeVersionSixSale(database)

        let upgrade = try database.rawConnection()
        defer { upgrade.close() }
        try applyMigrations(upgrade, upTo: 6)
        XCTAssertEqual(try upgrade.scalarInt("PRAGMA user_version"), 6)
        XCTAssertEqual(try triggerNames(upgrade), [
            "payment_amount_matches_sale_insert",
            "payment_amount_matches_sale_update"
        ])

        // Getting to v7 is what adds the third trigger.
        try applyMigrations(upgrade, upTo: 7)
        XCTAssertEqual(try upgrade.scalarInt("PRAGMA user_version"), 7)
        XCTAssertEqual(try triggerNames(upgrade), [
            "payment_amount_matches_sale_insert",
            "payment_amount_matches_sale_update",
            "sale_total_matches_payment_update"
        ])
        XCTAssertEqual(try upgrade.scalarText("PRAGMA integrity_check") ?? "", "ok")

        // The old sale is untouched by the upgrade.
        XCTAssertEqual(try upgrade.scalarInt("SELECT total_rupiah FROM sale"), 30_000)
        XCTAssertEqual(try upgrade.scalarInt("SELECT amount_rupiah FROM payment"), 30_000)

        // And the sale side now refuses a total that disagrees with the payment.
        do {
            try upgrade.execute("UPDATE sale SET total_rupiah = 31000")
            XCTFail("a sale total other than the payment must be rejected")
        } catch let error as StoreError {
            guard case .sqlite(_, let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(
                message.contains("sale total must equal payment amount"),
                "unexpected message \(message)"
            )
        }

        // Opening the store finishes the remaining migration.
        let store = try database.open()
        let finalVersion = try await store.currentSchemaVersion()
        XCTAssertEqual(finalVersion, Migration.latestVersion)
        let storedSale = try await store.sale(id: saleID)
        XCTAssertEqual(storedSale?.total, money(30_000))
        XCTAssertEqual(storedSale?.payment.amount, money(30_000))
        await store.close()
    }

    /// The other LR-3.1 probe case: a zero sale without a payment row may still
    /// be corrected, while a zero payment row keeps the guard in force.
    func testAZeroSaleWithoutAPaymentRowCanStillBeUpdated() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 10_000))
        let sale = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: nil))
        XCTAssertEqual(sale.total, .zero)
        await store.close()

        let connection = try database.rawConnection()
        defer { connection.close() }
        try LumaStore.configure(connection)

        // With the zero payment row present the sale side stays guarded.
        do {
            try connection.execute("UPDATE sale SET total_rupiah = 500")
            XCTFail("a total change must be rejected while a payment row exists")
        } catch {
            // Expected: the trigger compares against the stored zero payment.
        }

        // A sale with no payment row at all is no longer guarded.
        try connection.execute("DELETE FROM payment")
        try connection.execute("UPDATE sale SET total_rupiah = 500")
        XCTAssertEqual(try connection.scalarInt("SELECT total_rupiah FROM sale"), 500)
        XCTAssertEqual(try connection.scalarText("PRAGMA integrity_check") ?? "", "ok")
    }
}

private extension DiscountStoreTests {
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

    /// A schema v6 database with one paid sale: the v5 fixture with the v6
    /// migration applied over it, so the discount and PPN backfill runs for real.
    func makeVersionSixSale(_ database: TestDatabase) throws -> UUID {
        let saleID = try makeVersionFiveSale(database)
        let connection = try database.rawConnection()
        defer { connection.close() }
        try applyMigrations(connection, upTo: 6)
        return saleID
    }

    /// Trigger names in a database, sorted, for the payment-guard assertions.
    func triggerNames(_ connection: SQLiteConnection) throws -> [String] {
        let statement = try connection.prepare(
            "SELECT name FROM sqlite_master WHERE type = 'trigger' ORDER BY name"
        )
        var names: [String] = []
        while try statement.step() {
            if let name = statement.columnText(0) {
                names.append(name)
            }
        }
        return names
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
