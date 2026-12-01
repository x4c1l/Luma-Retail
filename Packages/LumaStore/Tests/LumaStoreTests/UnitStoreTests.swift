import XCTest
import LumaDomain
@testable import LumaStore

/// CAT-03/SAL-01 end to end: alternative units, fractional base quantities, the
/// stock each sale books, and what an archived unit or a rewritten base unit may
/// no longer do (LR-3.2).
final class UnitStoreTests: XCTestCase {
    private func makeStore(
        ppnRateBasisPoints: Int = 0,
        unitLabel: String = "bungkus",
        price: Int64 = 2_000,
        increment: Quantity = .one,
        opening: Quantity = Quantity(thousandths: 100_000)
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
                name: "Kopi Bubuk",
                baseUnitLabel: unitLabel,
                baseIncrement: increment,
                sellingPriceRupiah: price,
                openingQuantity: opening
            )
        )
        return (database, store, product)
    }

    private func makeBoxUnit(
        _ store: LumaStore,
        product: Product,
        label: String = "dus",
        factor: Quantity = Quantity(thousandths: 40_000),
        price: Int64 = 38_000,
        barcode: String? = nil
    ) async throws -> ProductUnit {
        try await store.createUnit(
            UnitDraft(
                productID: product.id,
                label: label,
                factor: factor,
                sellingPriceRupiah: price,
                barcode: barcode
            )
        )
    }

    private func money(_ rupiah: Int64) -> Money { Money(rupiah: rupiah) }

    // MARK: - D08/D09 unit management

    func testAnAlternativeUnitStoresItsFactorAndPreview() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await makeBoxUnit(store, product: product, barcode: "8990001")

        XCTAssertEqual(box.label, "dus")
        XCTAssertEqual(box.factor, Quantity(thousandths: 40_000))
        XCTAssertFalse(box.isBase)
        XCTAssertEqual(box.sellingPrice, money(38_000))
        XCTAssertEqual(box.barcode, "8990001")
        XCTAssertEqual(box.equivalenceText(baseUnitLabel: "bungkus"), "1 dus = 40 bungkus")

        let units = try await store.units(productID: product.id)
        XCTAssertEqual(units.map(\.label), ["bungkus", "dus"])
        XCTAssertTrue(units.first?.isBase == true)
        XCTAssertEqual(units.first?.factor, .one)
        await store.close()
        _ = database
    }

    func testAFactorOfZeroOrBelowIsRefused() async throws {
        let (database, store, product) = try await makeStore()
        for factor in [0, -1_000] {
            do {
                _ = try await store.createUnit(
                    UnitDraft(
                        productID: product.id,
                        label: "dus",
                        factor: Quantity(thousandths: Int64(factor)),
                        sellingPriceRupiah: 38_000
                    )
                )
                XCTFail("factor \(factor) must be refused")
            } catch let error as StoreError {
                guard case .invalidValue(let message) = error else {
                    return XCTFail("unexpected error \(error)")
                }
                XCTAssertTrue(message.contains("Faktor satuan"), "unexpected message \(message)")
            }
        }
        let remaining = try await store.units(productID: product.id)
        XCTAssertEqual(remaining.count, 1)
        await store.close()
        _ = database
    }

    func testADuplicateUnitLabelIsRefusedCaseInsensitively() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await makeBoxUnit(store, product: product)

        do {
            _ = try await store.createUnit(
                UnitDraft(
                    productID: product.id,
                    label: " DUS ",
                    factor: Quantity(thousandths: 20_000),
                    sellingPriceRupiah: 19_000
                )
            )
            XCTFail("a duplicate label must be refused")
        } catch let error as StoreError {
            guard case .duplicateUnitLabel(let label) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(label, "DUS")
        }
        await store.close()
        _ = database
    }

    func testADuplicateActiveBarcodeIsRefusedAcrossUnits() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.updateProduct(
            ProductDraft(
                id: product.id,
                name: product.name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: product.sellingPrice.rupiah,
                barcode: "8991234"
            )
        )
        do {
            _ = try await makeBoxUnit(store, product: product, barcode: "8991234")
            XCTFail("a barcode already used by an active unit must be refused")
        } catch let error as StoreError {
            guard case .duplicateBarcode(let barcode) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(barcode, "8991234")
        }
        await store.close()
        _ = database
    }

    func testAnAlternativeUnitWithoutAPriceCannotBeSold() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await store.createUnit(
            UnitDraft(
                productID: product.id,
                label: "dus",
                factor: Quantity(thousandths: 40_000)
            )
        )
        XCTAssertNil(box.sellingPrice)
        XCTAssertFalse(box.isSellable)

        do {
            _ = try await store.addToCart(productID: product.id, unitID: box.id, quantityThousandths: 1_000)
            XCTFail("a unit without a price must not be sellable")
        } catch let error as StoreError {
            guard case .unitNotSellable(let label) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(label, "dus")
        }
        await store.close()
        _ = database
    }

    // MARK: - D14 unit picker and the stock each line books

    func testOneBoxCostsOneBoxAndBooksFortyBungs() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await makeBoxUnit(store, product: product)

        let cart = try await store.addToCart(
            productID: product.id,
            unitID: box.id,
            quantityThousandths: 1_000
        )
        let line = try XCTUnwrap(cart.lines.first)
        XCTAssertEqual(line.unitLabel, "dus")
        XCTAssertEqual(line.quantity, .one)
        XCTAssertEqual(line.factor, Quantity(thousandths: 40_000))
        XCTAssertEqual(line.baseQuantity, Quantity(thousandths: 40_000))
        XCTAssertEqual(line.increment, .one)
        XCTAssertEqual(line.unitPrice, money(38_000))
        XCTAssertEqual(line.lineGross, money(38_000))
        XCTAssertEqual(cart.subtotal, money(38_000))

        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        let sold = try XCTUnwrap(sale.lines.first)
        XCTAssertEqual(sold.unitLabel, "dus")
        XCTAssertEqual(sold.quantity, Quantity(thousandths: 40_000))
        XCTAssertEqual(sold.displayQuantity, .one)
        XCTAssertEqual(sold.unitFactor, Quantity(thousandths: 40_000))
        XCTAssertEqual(sale.total, money(38_000))

        let balance = try await store.product(id: product.id)?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 60_000))
        let saleMovement = try await store.stockMovements(productID: product.id)
            .first { $0.kind == .sale }
        XCTAssertEqual(saleMovement?.quantityDelta, Quantity(thousandths: -40_000))
        XCTAssertEqual(saleMovement?.balanceAfter, Quantity(thousandths: 60_000))
        await store.close()
        _ = database
    }

    func testHalfABoxIsRefusedWhileAHalfKiloIsAllowed() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await makeBoxUnit(store, product: product)

        for quantity in [500, 1_500] {
            do {
                _ = try await store.addToCart(
                    productID: product.id,
                    unitID: box.id,
                    quantityThousandths: Int64(quantity)
                )
                XCTFail("\(quantity) thousandths of a box must be refused")
            } catch let error as StoreError {
                guard case .invalidValue(let message) = error else {
                    return XCTFail("unexpected error \(error)")
                }
                XCTAssertTrue(message.contains("jumlah bulat"), "unexpected message \(message)")
            }
        }

        // A product measured in kg sells half a kilo in the base unit.
        let (kiloDatabase, kiloStore, kiloProduct) = try await makeStore(
            unitLabel: "kg",
            price: 10_000,
            increment: Quantity(thousandths: 500),
            opening: Quantity(thousandths: 10_000)
        )
        let cart = try await kiloStore.addToCart(
            productID: kiloProduct.id,
            unitID: kiloProduct.baseUnitID,
            quantityThousandths: 500
        )
        XCTAssertEqual(cart.lines.first?.quantity, Quantity(thousandths: 500))
        XCTAssertEqual(cart.lines.first?.baseQuantity, Quantity(thousandths: 500))
        XCTAssertEqual(cart.subtotal, money(5_000))

        let sale = try await kiloStore.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.total, money(5_000))
        let movement = try await kiloStore.stockMovements(productID: kiloProduct.id)
            .first { $0.kind == .sale }
        XCTAssertEqual(movement?.quantityDelta, Quantity(thousandths: -500))
        XCTAssertEqual(movement?.balanceAfter, Quantity(thousandths: 9_500))
        let balance = try await kiloStore.product(id: kiloProduct.id)?.balance
        XCTAssertEqual(balance, Quantity(thousandths: 9_500))
        await kiloStore.close()
        await store.close()
        _ = kiloDatabase
        _ = database
    }

    func testTheSameProductOnTwoUnitsMakesTwoLines() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await makeBoxUnit(store, product: product)

        _ = try await store.addToCart(
            productID: product.id,
            unitID: product.baseUnitID,
            quantityThousandths: 2_000
        )
        let cart = try await store.addToCart(
            productID: product.id,
            unitID: box.id,
            quantityThousandths: 1_000
        )
        XCTAssertEqual(cart.lines.count, 2)
        XCTAssertEqual(cart.lines.map(\.unitLabel), ["bungkus", "dus"])
        XCTAssertEqual(cart.lines.map(\.quantity), [.init(thousandths: 2_000), .one])
        XCTAssertEqual(cart.subtotal, money(2 * 2_000 + 38_000))

        // The picker offers both units on each row.
        XCTAssertEqual(cart.lines.first?.availableUnits.map(\.label), ["bungkus", "dus"])
        await store.close()
        _ = database
    }

    func testALineMovesToAnotherUnitOnlyWhenTheQuantityIsExact() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await makeBoxUnit(store, product: product)

        _ = try await store.addToCart(
            productID: product.id,
            unitID: product.baseUnitID,
            quantityThousandths: 2_000
        )
        let cartBefore = try await store.currentCart()
        let lineID = try XCTUnwrap(cartBefore.lines.first?.id)
        do {
            _ = try await store.setCartLineUnit(lineID: lineID, unitID: box.id)
            XCTFail("2 bungkus is not a whole number of boxes")
        } catch let error as StoreError {
            guard case .invalidValue(let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(message.contains("jumlah bulat"), message)
        }

        // 40 bungkus is exactly one box.
        _ = try await store.setCartLineQuantity(lineID: lineID, quantityThousandths: 40_000)
        let boxed = try await store.setCartLineUnit(lineID: lineID, unitID: box.id)
        let line = try XCTUnwrap(boxed.lines.first)
        XCTAssertEqual(line.unitLabel, "dus")
        XCTAssertEqual(line.quantity, .one)
        XCTAssertEqual(line.unitPrice, money(38_000))
        XCTAssertEqual(boxed.subtotal, money(38_000))

        let back = try await store.setCartLineUnit(
            lineID: lineID,
            unitID: product.baseUnitID
        )
        XCTAssertEqual(back.lines.first?.unitLabel, "bungkus")
        XCTAssertEqual(back.lines.first?.quantity, Quantity(thousandths: 40_000))
        XCTAssertEqual(back.subtotal, money(80_000))
        await store.close()
        _ = database
    }

    func testAnArchivedUnitIsHidFromNewSalesAndCannotBeArchivedUnderAnOpenLine() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await makeBoxUnit(store, product: product)

        _ = try await store.addToCart(
            productID: product.id,
            unitID: box.id,
            quantityThousandths: 1_000
        )
        do {
            try await store.archiveUnit(id: box.id)
            XCTFail("a unit in the open cart must not be archived")
        } catch let error as StoreError {
            guard case .unitInUseByCart = error else {
                return XCTFail("unexpected error \(error)")
            }
        }

        _ = try await store.clearCart()
        try await store.archiveUnit(id: box.id)

        do {
            _ = try await store.addToCart(
                productID: product.id,
                unitID: box.id,
                quantityThousandths: 1_000
            )
            XCTFail("an archived unit must not be sellable")
        } catch let error as StoreError {
            guard case .unitNotSellable(let label) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(label, "dus")
        }
        let units = try await store.units(productID: product.id)
        XCTAssertEqual(units.map(\.isActive), [true, false])
        await store.close()
        _ = database
    }

    func testTheBaseUnitOfAProductWithHistoryCannotBeRewritten() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 1_000
        )
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

        do {
            _ = try await store.updateProduct(
                ProductDraft(
                    id: product.id,
                    name: product.name,
                    baseUnitLabel: "pak",
                    sellingPriceRupiah: product.sellingPrice.rupiah
                )
            )
            XCTFail("the base unit must not change once stock history exists")
        } catch let error as StoreError {
            guard case .invalidValue(let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(
                message.contains("riwayat stok"),
                "unexpected message \(message)"
            )
        }

        // The price alone may still change.
        _ = try await store.updateProduct(
            ProductDraft(
                id: product.id,
                name: product.name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 2_500
            )
        )
        await store.close()
        _ = database
    }

    // MARK: - Discount and PPN on fractional quantities

    func testDiscountAndTaxStayCorrectForHalfKilos() async throws {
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
            ProductDraft(
                name: "Kopi",
                baseUnitLabel: "kg",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 10_000,
                openingQuantity: Quantity(thousandths: 10_000)
            )
        )
        let tea = try await store.createProduct(
            ProductDraft(
                name: "Teh",
                baseUnitLabel: "kg",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 10_000,
                openingQuantity: Quantity(thousandths: 10_000)
            )
        )
        _ = try await store.addToCart(
            productID: coffee.id,
            unitID: coffee.baseUnitID,
            quantityThousandths: 500
        )
        let cart = try await store.addToCart(
            productID: tea.id,
            unitID: tea.baseUnitID,
            quantityThousandths: 500
        )
        XCTAssertEqual(cart.subtotal, money(10_000))

        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let discounted = try await store.currentCart()
        XCTAssertEqual(discounted.discountAmount, money(1_000))
        XCTAssertEqual(discounted.taxBase, money(9_000))
        XCTAssertEqual(discounted.taxAmount, money(990))
        XCTAssertEqual(discounted.total, money(9_990))

        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.subtotal, money(10_000))
        XCTAssertEqual(sale.total, money(9_990))
        XCTAssertEqual(sale.lines.map(\.allocatedDiscount), [money(500), money(500)])
        await store.close()
        _ = database
    }

    // MARK: - History and barcode precedence

    func testAReceiptKeepsItsUnitAfterTheUnitIsEditedAndArchived() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await makeBoxUnit(store, product: product)
        _ = try await store.addToCart(
            productID: product.id,
            unitID: box.id,
            quantityThousandths: 2_000
        )
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )

        _ = try await store.updateUnit(
            UnitDraft(
                id: box.id,
                productID: product.id,
                label: "karton",
                factor: Quantity(thousandths: 20_000),
                sellingPriceRupiah: 19_000
            )
        )
        try await store.archiveUnit(id: box.id)

        let fetched = try await store.sale(id: sale.id)
        let reread = try XCTUnwrap(fetched)
        let line = try XCTUnwrap(reread.lines.first)
        XCTAssertEqual(line.unitLabel, "dus")
        XCTAssertEqual(line.displayQuantity, Quantity(thousandths: 2_000))
        XCTAssertEqual(line.unitPrice, money(38_000))
        XCTAssertEqual(line.lineGross, money(76_000))
        XCTAssertEqual(reread.total, money(76_000))
        await store.close()
        _ = database
    }

    /// Bagian C: the precedence rule is a permanent test, not a one-off probe.
    func testAnActiveProductWinsAReusedBarcode() async throws {
        let (database, store) = try await makeStoreOnly()
        let first = try await store.createProduct(
            ProductDraft(
                name: "Kopi Lama",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 2_000,
                barcode: "8997777"
            )
        )
        try await store.archiveProduct(id: first.id)

        let second = try await store.createProduct(
            ProductDraft(
                name: "Kopi Baru",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 3_000,
                barcode: "8997777"
            )
        )
        guard case .active(let summary) = try await store.matchBarcode("8997777") else {
            return XCTFail("the active product must win the reused barcode")
        }
        XCTAssertEqual(summary.id, second.id)

        // Restoring the old product would duplicate the active code, so the
        // store refuses it instead of leaving two active owners.
        do {
            try await store.restoreProduct(id: first.id)
            XCTFail("restoring a duplicate active barcode must be refused")
        } catch let error as StoreError {
            guard case .duplicateBarcode(let barcode) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(barcode, "8997777")
        }
        await store.close()
        _ = database
    }

    private func makeStoreOnly() async throws -> (TestDatabase, LumaStore) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        return (database, store)
    }
}
