import XCTest
import LumaDomain
@testable import LumaStore

/// STK-01, STK-02 and STK-03: goods receipt, count correction, the negative
/// balance list and the single stock writer behind every path.
final class StockStoreTests: XCTestCase {
    private func makeStore(
        unitLabel: String = "bungkus",
        increment: Quantity = .one,
        price: Int64 = 2_500,
        opening: Quantity? = nil
    ) async throws -> (TestDatabase, LumaStore, Product) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(try makeShop())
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

    /// `1 dus = 40 bungkus` in thousandths, the story fixture.
    private func addBoxUnit(_ store: LumaStore, product: Product) async throws -> ProductUnit {
        try await store.createUnit(
            UnitDraft(
                productID: product.id,
                label: "dus",
                factor: Quantity(thousandths: 40_000),
                sellingPriceRupiah: 100_000
            )
        )
    }

    private func money(_ rupiah: Int64) -> Money { Money(rupiah: rupiah) }

    // MARK: - STK-01 receipt

    /// The story fixture: one box of forty bags adds 40.000 thousandths and
    /// carries a cost of Rp3.000 per bag from Rp120.000 for the box.
    func testReceiptOfOneBoxOfFortyAddsFortyThousandAtThreeThousandPerBag() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await addBoxUnit(store, product: product)

        let movement = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: box.id,
                quantityThousandths: 1_000,
                costPerUnitRupiah: 120_000,
                supplier: "CV Sumber Makmur",
                sourceReference: "Nota 001"
            )
        )

        XCTAssertEqual(movement.kind, .receipt)
        XCTAssertEqual(movement.quantityDelta, Quantity(thousandths: 40_000))
        XCTAssertEqual(movement.balanceBefore, .zero)
        XCTAssertEqual(movement.balanceAfter, Quantity(thousandths: 40_000))
        XCTAssertEqual(movement.unitCost, money(3_000))
        XCTAssertEqual(movement.supplier, "CV Sumber Makmur")
        XCTAssertEqual(movement.sourceReference, "Nota 001")

        let updated = try await requireProduct(store, product.id)
        XCTAssertEqual(updated.balance, Quantity(thousandths: 40_000))
        XCTAssertEqual(updated.lastCost, money(3_000))
        XCTAssertEqual(updated.costSource, .receipt)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(
            try connection.scalarInt(
                "SELECT quantity_thousandths FROM stock_balance WHERE product_id = '\(product.id.uuidString)'"
            ),
            40_000
        )
        XCTAssertEqual(try connection.scalarText("PRAGMA integrity_check") ?? "", "ok")
        await store.close()
    }

    /// A receipt without a cost keeps the cost the previous receipt carried.
    func testReceiptWithoutACostKeepsThePreviousCost() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 10_000,
                costPerUnitRupiah: 3_000
            )
        )
        let second = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 5_000
            )
        )

        XCTAssertEqual(second.unitCost, money(3_000))
        XCTAssertEqual(second.quantityDelta, Quantity(thousandths: 5_000))
        XCTAssertEqual(second.balanceAfter, Quantity(thousandths: 15_000))

        let updated = try await requireProduct(store, product.id)
        XCTAssertEqual(updated.lastCost, money(3_000))
        XCTAssertEqual(updated.costSource, .receipt)
        let lastCost = try await store.lastReceiptCost(productID: product.id)
        XCTAssertEqual(lastCost, money(3_000))
        await store.close()
        _ = database
    }

    /// A per-unit cost that does not divide evenly is rounded half-up once, and
    /// only the integer is stored.
    func testReceiptCostIsRoundedHalfUpPerBaseUnit() async throws {
        let (database, store, product) = try await makeStore()
        // 1 dus = 3 bungkus: Rp10.001 / 3 = Rp3.333,67 -> Rp3.334.
        let unit = try await store.createUnit(
            UnitDraft(
                productID: product.id,
                label: "pak",
                factor: Quantity(thousandths: 3_000)
            )
        )
        let movement = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: unit.id,
                quantityThousandths: 1_000,
                costPerUnitRupiah: 10_001
            )
        )
        XCTAssertEqual(movement.quantityDelta, Quantity(thousandths: 3_000))
        XCTAssertEqual(movement.unitCost, money(3_334))
        await store.close()
        _ = database
    }

    /// Half a box is not something a receipt can express, and an overflowing
    /// quantity is refused rather than clamped.
    func testReceiptRefusesQuantitiesItCannotStoreExactly() async throws {
        let (database, store, product) = try await makeStore()
        let box = try await addBoxUnit(store, product: product)

        do {
            _ = try await store.receiveStock(
                StockReceiptRequest(
                    productID: product.id,
                    unitID: box.id,
                    quantityThousandths: 500
                )
            )
            XCTFail("half a box must be refused")
        } catch let error as StoreError {
            guard case .invalidValue(let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(message.contains("dus"), "unexpected message \(message)")
        }

        do {
            _ = try await store.receiveStock(
                StockReceiptRequest(
                    productID: product.id,
                    unitID: box.id,
                    quantityThousandths: Int64.max
                )
            )
            XCTFail("an overflowing quantity must be refused")
        } catch {
            // Expected: input error, not a clamped posting.
        }

        let unchanged = try await requireProduct(store, product.id)
        XCTAssertEqual(unchanged.balance, .zero)
        let history = try await store.stockMovements(productID: product.id)
        XCTAssertTrue(history.isEmpty)
        await store.close()
        _ = database
    }

    /// Receiving into an archived product is refused instead of posting stock
    /// nobody can sell.
    func testReceiptIntoAnArchivedProductIsRefused() async throws {
        let (database, store, product) = try await makeStore()
        try await store.archiveProduct(id: product.id)
        do {
            _ = try await store.receiveStock(
                StockReceiptRequest(
                    productID: product.id,
                    unitID: product.baseUnitID,
                    quantityThousandths: 1_000
                )
            )
            XCTFail("an archived product must not receive stock")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        await store.close()
        _ = database
    }

    // MARK: - STK-02 count

    /// 10 counted as 8 posts a delta of −2 with the balances either side.
    func testCountCorrectionFromTenToEightRecordsAMinusTwoDelta() async throws {
        let (database, store, product) = try await makeStore(
            opening: Quantity(thousandths: 10_000)
        )

        let counted = try await store.correctStockCount(
            StockCountRequest(
                productID: product.id,
                countedThousandths: 8_000,
                reason: "Hitung ulang rak depan",
                expectedThousandths: 10_000
            )
        )
        let movement = try XCTUnwrap(counted)
        XCTAssertEqual(movement.kind, .count)
        XCTAssertEqual(movement.quantityDelta, Quantity(thousandths: -2_000))
        XCTAssertEqual(movement.balanceBefore, Quantity(thousandths: 10_000))
        XCTAssertEqual(movement.balanceAfter, Quantity(thousandths: 8_000))
        XCTAssertEqual(movement.reason, "Hitung ulang rak depan")

        let updated = try await requireProduct(store, product.id)
        XCTAssertEqual(updated.balance, Quantity(thousandths: 8_000))
        await store.close()
        _ = database
    }

    /// A sale may push the balance below zero, and a count can close it.
    func testCountCorrectionClosesANegativeBalance() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 5_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

        let sold = try await requireProduct(store, product.id)
        XCTAssertEqual(sold.balance, Quantity(thousandths: -5_000))

        let counted = try await store.correctStockCount(
            StockCountRequest(
                productID: product.id,
                countedThousandths: 0,
                reason: "Barang habis, saldo minus ditutup",
                expectedThousandths: -5_000
            )
        )
        let movement = try XCTUnwrap(counted)
        XCTAssertEqual(movement.balanceBefore, Quantity(thousandths: -5_000))
        XCTAssertEqual(movement.balanceAfter, .zero)
        XCTAssertEqual(movement.quantityDelta, Quantity(thousandths: 5_000))
        await store.close()
        _ = database
    }

    /// A count that matches closes the sheet without a movement.
    func testCountWithoutADifferencePostsNoMovement() async throws {
        let (database, store, product) = try await makeStore(
            opening: Quantity(thousandths: 10_000)
        )
        let before = try await store.stockMovements(productID: product.id)

        let movement = try await store.correctStockCount(
            StockCountRequest(
                productID: product.id,
                countedThousandths: 10_000,
                reason: "Cocok",
                expectedThousandths: 10_000
            )
        )
        XCTAssertNil(movement)

        let after = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(after.count, before.count)
        XCTAssertEqual(after.last?.kind, .opening)
        await store.close()
        _ = database
    }

    /// A balance that moved while the sheet was open is a recount, not an
    /// overwrite.
    func testCountRefusesWhenTheBalanceChangedSinceTheSheetOpened() async throws {
        let (database, store, product) = try await makeStore(
            opening: Quantity(thousandths: 10_000)
        )
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 1_000
            )
        )
        do {
            _ = try await store.correctStockCount(
                StockCountRequest(
                    productID: product.id,
                    countedThousandths: 9_000,
                    reason: "Hitung ulang",
                    expectedThousandths: 10_000
                )
            )
            XCTFail("a stale balance must be refused")
        } catch let error as StoreError {
            XCTAssertEqual(error, .stockChangedSinceCount)
        }

        let unchanged = try await requireProduct(store, product.id)
        XCTAssertEqual(unchanged.balance, Quantity(thousandths: 11_000))
        await store.close()
        _ = database
    }

    /// A count needs a reason, and the counted balance cannot be negative.
    func testCountRefusesAnEmptyReasonOrANegativeCount() async throws {
        let (database, store, product) = try await makeStore(
            opening: Quantity(thousandths: 10_000)
        )
        do {
            _ = try await store.correctStockCount(
                StockCountRequest(
                    productID: product.id,
                    countedThousandths: 8_000,
                    reason: "   "
                )
            )
            XCTFail("an empty reason must be refused")
        } catch let error as StoreError {
            guard case .invalidValue(let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(message.contains("Alasan"), "unexpected message \(message)")
        }
        do {
            _ = try await store.correctStockCount(
                StockCountRequest(
                    productID: product.id,
                    countedThousandths: -1_000,
                    reason: "Salah ketik"
                )
            )
            XCTFail("a negative count must be refused")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        await store.close()
        _ = database
    }

    /// STK-01: selling 3 at a balance of 1 leaves −2, and a later receipt of
    /// 5 brings the stock back to 3; the history keeps both movements with
    /// their sources and the alert list lets go.
    func testReceiptAfterANegativeSaleBringsTheStockBackToPositive() async throws {
        let (database, store, product) = try await makeStore(
            opening: Quantity(thousandths: 1_000)
        )

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 3_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))
        let belowZero = try await requireProduct(store, product.id)
        XCTAssertEqual(belowZero.balance, Quantity(thousandths: -2_000))
        let negativeAfterSale = try await store.productsWithNegativeBalance()
        XCTAssertEqual(negativeAfterSale.map(\.id), [product.id])

        let receipt = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 5_000,
                supplier: "CV Sumber Makmur",
                sourceReference: "Nota 009"
            )
        )
        XCTAssertEqual(receipt.kind, .receipt)
        XCTAssertEqual(receipt.balanceBefore, Quantity(thousandths: -2_000))
        XCTAssertEqual(receipt.balanceAfter, Quantity(thousandths: 3_000))

        let recovered = try await requireProduct(store, product.id)
        XCTAssertEqual(recovered.balance, Quantity(thousandths: 3_000))
        let negativeAfterReceipt = try await store.productsWithNegativeBalance()
        XCTAssertTrue(negativeAfterReceipt.isEmpty)

        let history = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(history.map(\.kind), [.opening, .sale, .receipt])
        XCTAssertEqual(history.last?.supplier, "CV Sumber Makmur")
        XCTAssertEqual(history.last?.sourceReference, "Nota 009")
        await store.close()
        _ = database
    }

    /// STK-03: a fractional kilo sale reduces the balance by exactly the
    /// fraction sold, here 0,5 kg.
    func testFractionalKiloSaleReducesTheBalanceByHalfAKilo() async throws {
        let (database, store, product) = try await makeStore(
            unitLabel: "kg",
            increment: Quantity(thousandths: 500),
            opening: Quantity(thousandths: 2_000)
        )

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 500)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

        let updated = try await requireProduct(store, product.id)
        XCTAssertEqual(updated.balance, Quantity(thousandths: 1_500))
        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.last?.kind, .sale)
        XCTAssertEqual(movements.last?.quantityDelta, Quantity(thousandths: -500))
        XCTAssertEqual(movements.last?.balanceAfter, Quantity(thousandths: 1_500))
        await store.close()
        _ = database
    }

    // MARK: - One writer, one balance

    /// Opening, receipt, sale and count all land in the same tables through the
    /// same writer, so the last balance always equals the last movement.
    func testEveryStockPathKeepsMovementAndBalanceInStep() async throws {
        let (database, store, product) = try await makeStore(
            opening: Quantity(thousandths: 10_000)
        )
        let box = try await addBoxUnit(store, product: product)
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: box.id,
                quantityThousandths: 1_000,
                costPerUnitRupiah: 120_000
            )
        )
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))
        _ = try await store.correctStockCount(
            StockCountRequest(
                productID: product.id,
                countedThousandths: 50_000,
                reason: "Stok opname"
            )
        )

        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.map(\.kind), [.opening, .receipt, .sale, .count])
        for (index, movement) in movements.enumerated() {
            XCTAssertEqual(
                movement.balanceAfter.thousandths,
                movement.balanceBefore.thousandths + movement.quantityDelta.thousandths
            )
            if index > 0 {
                XCTAssertEqual(
                    movement.balanceBefore,
                    movements[index - 1].balanceAfter,
                    "gap between movement \(index - 1) and \(index)"
                )
            }
        }
        XCTAssertEqual(movements.last?.balanceAfter, Quantity(thousandths: 50_000))

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(
            try connection.scalarInt(
                "SELECT quantity_thousandths FROM stock_balance WHERE product_id = '\(product.id.uuidString)'"
            ),
            50_000
        )
        // The balance row always equals the newest movement's balance_after.
        XCTAssertEqual(
            try connection.scalarInt("""
                SELECT count(*) FROM stock_balance b
                WHERE b.product_id = '\(product.id.uuidString)'
                  AND b.quantity_thousandths <> (
                      SELECT balance_after_thousandths FROM stock_movement
                      WHERE product_id = b.product_id
                      ORDER BY event_at_ms DESC, rowid DESC LIMIT 1
                  )
                """),
            0
        )
        XCTAssertEqual(try connection.scalarText("PRAGMA integrity_check") ?? "", "ok")
        await store.close()
    }

    // MARK: - STK-03 reads

    /// The history is ordered by event time, with rowid as the tie-break, and it
    /// carries the source, the supplier and the reason.
    func testHistoryIsOrderedByEventTimeAndCarriesTheSource() async throws {
        let (database, store, product) = try await makeStore()
        let first = Date(timeIntervalSince1970: 1_000)
        let second = Date(timeIntervalSince1970: 2_000)
        let third = Date(timeIntervalSince1970: 3_000)

        // Written out of order on purpose.
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 3_000,
                costPerUnitRupiah: 1_000,
                supplier: "Toko B",
                sourceReference: "Nota B",
                occurredAt: third
            )
        )
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 1_000,
                costPerUnitRupiah: 1_000,
                supplier: "Toko A",
                sourceReference: "Nota A",
                occurredAt: first
            )
        )
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 2_000,
                costPerUnitRupiah: 1_000,
                supplier: "Toko C",
                sourceReference: "Nota C",
                occurredAt: second
            )
        )

        let history = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(history.map(\.occurredAt), [first, second, third])
        XCTAssertEqual(history.map(\.sourceReference), ["Nota A", "Nota C", "Nota B"])
        XCTAssertEqual(history.map(\.supplier), ["Toko A", "Toko C", "Toko B"])
        await store.close()
        _ = database
    }

    /// Deterministic repro for same-millisecond writes with inverted UUIDs:
    /// `stockMovements` must follow write order (`rowid`) and survive VACUUM + backup/restore.
    func testSameMillisecondMovementsPreserveWriteOrderAgainstInvertedUUIDs() async throws {
        let (database, store, product) = try await makeStore(
            opening: Quantity(thousandths: 10_000)
        )
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 5_000,
                costPerUnitRupiah: 2_000,
                supplier: "CV Pertama",
                sourceReference: "Nota-1"
            )
        )
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))
        _ = try await store.correctStockCount(
            StockCountRequest(
                productID: product.id,
                countedThousandths: 20_000,
                reason: "Opname"
            )
        )

        let raw = try database.rawConnection()
        var rowIDs: [Int64] = []
        let select = try raw.prepare(
            "SELECT rowid FROM stock_movement WHERE product_id = ? ORDER BY rowid"
        )
        try select.bindText(product.id.uuidString, at: 1)
        while try select.step() {
            rowIDs.append(select.columnInt64(0))
        }
        XCTAssertEqual(rowIDs.count, 4)

        let invertedUUIDs = [
            "FFFFFFFF-0000-4000-8000-000000000001",
            "BBBBBBBB-0000-4000-8000-000000000002",
            "77777777-0000-4000-8000-000000000003",
            "00000000-0000-4000-8000-000000000004"
        ]
        let sameTimestampMs: Int64 = 1_700_000_000_000
        for (rowID, forcedUUID) in zip(rowIDs, invertedUUIDs) {
            let update = try raw.prepare(
                "UPDATE stock_movement SET id = ?, event_at_ms = ? WHERE rowid = ?"
            )
            try update.bindText(forcedUUID, at: 1)
            try update.bindInt64(sameTimestampMs, at: 2)
            try update.bindInt64(rowID, at: 3)
            try update.run()
        }
        raw.close()

        let history = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(history.map(\.kind), [.opening, .receipt, .sale, .count])
        XCTAssertEqual(history.map(\.id.uuidString), invertedUUIDs)
        for index in 1..<history.count {
            XCTAssertEqual(history[index].balanceBefore, history[index - 1].balanceAfter)
        }
        XCTAssertEqual(history.last?.balanceAfter, Quantity(thousandths: 20_000))

        // Verify VACUUM and backup/restore both preserve relative rowid order.
        let vacuumConn = try database.rawConnection()
        try vacuumConn.execute("VACUUM")
        vacuumConn.close()
        let afterVacuum = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(afterVacuum.map(\.kind), [.opening, .receipt, .sale, .count])

        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("stock-rowid-\(UUID().uuidString).lumabackup")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        _ = try await store.exportBackup(to: backupURL)
        await store.close()

        let restoredDB = try makeTestDatabase()
        let restoredStore = try restoredDB.open()
        let preview = try await restoredStore.inspectBackup(at: backupURL)
        _ = try await restoredStore.replaceStore(using: preview)
        let afterRestore = try await restoredStore.stockMovements(productID: product.id)
        XCTAssertEqual(afterRestore.map(\.kind), [.opening, .receipt, .sale, .count])
        XCTAssertEqual(afterRestore.map(\.id.uuidString), invertedUUIDs)
        await restoredStore.close()
        _ = restoredDB
        _ = database
    }

    /// Deterministic repro for same-millisecond receipts with inverted UUIDs:
    /// `lastReceiptCost` and follow-up costless receipts must pick the last written receipt.
    func testSameMillisecondReceiptsUseWriteOrderForLastReceiptCost() async throws {
        let (database, store, product) = try await makeStore(opening: nil)
        let sameTime = Date(epochMilliseconds: 1_700_000_123_456)
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 2_000,
                costPerUnitRupiah: 1_800,
                occurredAt: sameTime
            )
        )
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 2_000,
                costPerUnitRupiah: 2_400,
                occurredAt: sameTime
            )
        )

        let raw = try database.rawConnection()
        var rowIDs: [Int64] = []
        let select = try raw.prepare(
            "SELECT rowid FROM stock_movement WHERE product_id = ? AND kind = 'receipt' ORDER BY rowid"
        )
        try select.bindText(product.id.uuidString, at: 1)
        while try select.step() {
            rowIDs.append(select.columnInt64(0))
        }
        XCTAssertEqual(rowIDs.count, 2)

        let invertedUUIDs = [
            "FFFFFFFF-0000-4000-8000-000000000010",
            "00000000-0000-4000-8000-000000000020"
        ]
        for (rowID, forcedUUID) in zip(rowIDs, invertedUUIDs) {
            let update = try raw.prepare("UPDATE stock_movement SET id = ? WHERE rowid = ?")
            try update.bindText(forcedUUID, at: 1)
            try update.bindInt64(rowID, at: 2)
            try update.run()
        }
        raw.close()

        let latestCost = try await store.lastReceiptCost(productID: product.id)
        XCTAssertEqual(latestCost, Money(rupiah: 2_400))

        let inherited = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 1_000,
                occurredAt: Date(epochMilliseconds: 1_700_000_123_500)
            )
        )
        XCTAssertEqual(inherited.unitCost, Money(rupiah: 2_400))
        await store.close()
        _ = database
    }

    /// Archiving hides a product from new work but keeps what happened to it.
    func testAnArchivedProductStillShowsItsHistory() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 2_000,
                supplier: "CV Sumber"
            )
        )
        try await store.archiveProduct(id: product.id)

        let history = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.supplier, "CV Sumber")
        let archived = try await requireProduct(store, product.id)
        XCTAssertFalse(archived.isActive)
        await store.close()
        _ = database
    }

    /// The negative balance list is what epic 4 builds the warning screen on.
    func testNegativeBalanceQueryListsOnlyProductsBelowZero() async throws {
        let (database, store, product) = try await makeStore()
        let other = try await store.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "kg",
                sellingPriceRupiah: 10_000,
                openingQuantity: Quantity(thousandths: 5_000)
            )
        )
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 5_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

        let negative = try await store.productsWithNegativeBalance()
        XCTAssertEqual(negative.map(\.id), [product.id])
        XCTAssertEqual(negative.first?.balance, Quantity(thousandths: -5_000))
        XCTAssertFalse(negative.contains { $0.id == other.id })
        await store.close()
        _ = database
    }

    /// D04/D05: the list carries active products below zero only, and each row
    /// holds the balance in the base unit and the price the alert row shows.
    func testNegativeBalanceListCarriesBaseUnitRowsAndSkipsArchived() async throws {
        let (database, store, product) = try await makeStore()
        let positive = try await store.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "kg",
                sellingPriceRupiah: 10_000,
                openingQuantity: Quantity(thousandths: 5_000)
            )
        )
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 2_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

        let listed = try await store.productsWithNegativeBalance()
        XCTAssertEqual(listed.map(\.id), [product.id])
        XCTAssertEqual(listed.first?.balance, Quantity(thousandths: -2_000))
        XCTAssertEqual(listed.first?.baseUnitLabel, "bungkus")
        XCTAssertEqual(listed.first?.sellingPrice, Money(rupiah: 2_500))
        XCTAssertTrue(listed.allSatisfy(\.isActive))
        XCTAssertFalse(listed.contains { $0.id == positive.id })

        // Archiving keeps the history but ends the live warning: the owner
        // cannot receive or count stock on an archived product.
        try await store.archiveProduct(id: product.id)
        let afterArchive = try await store.productsWithNegativeBalance()
        XCTAssertTrue(afterArchive.isEmpty)
        await store.close()
        _ = database
    }

    /// D05: a receipt and a count correction each close the balance, so the
    /// alert leaves the list after the write while the history stays.
    func testResolvedBalanceLeavesTheAlertList() async throws {
        let (database, store, product) = try await makeStore()
        _ = try await store.addToCart(productID: product.id, quantityThousandths: 3_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))
        let belowZero = try await store.productsWithNegativeBalance()
        XCTAssertEqual(belowZero.count, 1)

        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: product.baseUnitID,
                quantityThousandths: 5_000
            )
        )
        let afterReceipt = try await store.productsWithNegativeBalance()
        XCTAssertTrue(afterReceipt.isEmpty)

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 10_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))
        let belowAgain = try await store.productsWithNegativeBalance()
        XCTAssertEqual(belowAgain.count, 1)

        let correction = try await store.correctStockCount(
            StockCountRequest(
                productID: product.id,
                countedThousandths: 0,
                reason: "Hitung ulang"
            )
        )
        XCTAssertNotNil(correction)
        let afterCount = try await store.productsWithNegativeBalance()
        XCTAssertTrue(afterCount.isEmpty)

        let resolved = try await store.product(id: product.id)
        XCTAssertEqual(resolved?.balance, .zero)
        let history = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(history.count, 4)
        await store.close()
        _ = database
    }
}

private extension StockStoreTests {
    /// Product read with the async call outside the assertion autoclosure.
    func requireProduct(_ store: LumaStore, _ id: UUID) async throws -> Product {
        let found = try await store.product(id: id)
        return try XCTUnwrap(found)
    }
}
