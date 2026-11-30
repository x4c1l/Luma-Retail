import XCTest
import LumaDomain
@testable import LumaStore

final class ProductStoreTests: XCTestCase {
    /// Opens the store with the shop row already created, which every catalog
    /// write requires.
    private func makeStoreWithShop() async throws -> (TestDatabase, LumaStore) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        return (database, store)
    }

    private func draft(
        name: String = "Kopi Bubuk",
        price: Int64 = 25_000,
        barcode: String? = "089686010123",
        opening: Quantity? = nil,
        openingCost: Int64? = nil
    ) -> ProductDraft {
        ProductDraft(
            name: name,
            baseUnitLabel: "bungkus",
            sellingPriceRupiah: price,
            barcode: barcode,
            openingQuantity: opening,
            openingCostRupiah: openingCost
        )
    }

    func testCreatesAndReadsProduct() async throws {
        let (database, store) = try await makeStoreWithShop()

        let created = try await store.createProduct(draft())
        XCTAssertEqual(created.name, "Kopi Bubuk")
        XCTAssertEqual(created.sellingPrice, Money(rupiah: 25_000))
        XCTAssertEqual(created.baseUnitLabel, "bungkus")
        XCTAssertEqual(created.baseIncrement, .one)
        XCTAssertEqual(created.balance, .zero)
        XCTAssertEqual(created.barcode, "089686010123")
        XCTAssertTrue(created.isActive)
        XCTAssertFalse(created.hasMovements)

        let loaded = try await store.product(id: created.id)
        XCTAssertEqual(loaded, created)

        let listed = try await store.listProducts(ProductQuery())
        XCTAssertEqual(listed.map(\.name), ["Kopi Bubuk"])
        XCTAssertEqual(listed.first?.sellingPrice.rupiah, 25_000)
        XCTAssertEqual(listed.first?.barcode, "089686010123")
        await store.close()
        _ = database
    }

    func testUpdatesNameAndPriceWithoutTouchingBalance() async throws {
        let (database, store) = try await makeStoreWithShop()
        let created = try await store.createProduct(
            draft(opening: Quantity(thousandths: 5_000))
        )

        var update = draft(name: "Kopi Bubuk Premium", price: 30_000)
        update.id = created.id
        update.barcode = "089686010123"
        let updated = try await store.updateProduct(update)

        XCTAssertEqual(updated.id, created.id)
        XCTAssertEqual(updated.name, "Kopi Bubuk Premium")
        XCTAssertEqual(updated.sellingPrice.rupiah, 30_000)
        XCTAssertEqual(updated.balance, Quantity(thousandths: 5_000))

        let movements = try await store.stockMovements(productID: created.id)
        XCTAssertEqual(movements.count, 1, "a rename must not add movement rows")
        await store.close()
        _ = database
    }

    func testLeadingZerosArePreservedAndSearchable() async throws {
        let (database, store) = try await makeStoreWithShop()
        _ = try await store.createProduct(draft(name: "Susu Kental", barcode: "0001234567890"))

        let byBarcode = try await store.listProducts(ProductQuery(search: "0001234567890"))
        XCTAssertEqual(byBarcode.count, 1)
        XCTAssertEqual(byBarcode.first?.barcode, "0001234567890")

        let partial = try await store.listProducts(ProductQuery(search: "0123456"))
        XCTAssertEqual(partial.count, 1)

        let byName = try await store.listProducts(ProductQuery(search: "susu"))
        XCTAssertEqual(byName.count, 1)
        await store.close()
        _ = database
    }

    func testDuplicateActiveBarcodeIsRejectedAsDomainError() async throws {
        let (database, store) = try await makeStoreWithShop()
        _ = try await store.createProduct(draft(name: "Produk A", barcode: "899123"))

        do {
            _ = try await store.createProduct(draft(name: "Produk B", barcode: "899123"))
            XCTFail("an active duplicate barcode must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .duplicateBarcode("899123"))
        }

        let listed = try await store.listProducts(ProductQuery())
        XCTAssertEqual(listed.map(\.name), ["Produk A"])
        await store.close()
        _ = database
    }

    func testArchiveFreesTheBarcodeAndRestoreTakesItBack() async throws {
        let (database, store) = try await makeStoreWithShop()
        let first = try await store.createProduct(draft(name: "Produk Lama", barcode: "777"))

        try await store.archiveProduct(id: first.id)
        let archived = try await store.listProducts(ProductQuery(filter: .archived))
        XCTAssertEqual(archived.map(\.id), [first.id])
        let activeNow = try await store.listProducts(ProductQuery())
        XCTAssertEqual(activeNow.count, 0)

        // The archived code is free for another active product.
        let second = try await store.createProduct(draft(name: "Produk Baru", barcode: "777"))
        XCTAssertEqual(second.barcode, "777")

        // Reactivating the archived owner now conflicts.
        do {
            try await store.restoreProduct(id: first.id)
            XCTFail("restore must fail while another active product owns the code")
        } catch let error as StoreError {
            XCTAssertEqual(error, .duplicateBarcode("777"))
        }

        let stillArchived = try await store.product(id: first.id)
        XCTAssertEqual(stillArchived?.isActive, false)
        await store.close()
        _ = database
    }

    func testRestoreSucceedsWhenTheCodeIsFree() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(draft(barcode: "12345"))
        try await store.archiveProduct(id: product.id)

        try await store.restoreProduct(id: product.id)

        let restored = try await store.product(id: product.id)
        XCTAssertEqual(restored?.isActive, true)
        XCTAssertEqual(restored?.barcode, "12345")
        XCTAssertEqual(restored?.archivedAt, nil)
        let active = try await store.listProducts(ProductQuery())
        XCTAssertEqual(active.map(\.id), [product.id])
        await store.close()
        _ = database
    }

    func testOpeningBalanceWritesMovementAndBalanceTogether() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(
            draft(opening: Quantity(thousandths: 12_500), openingCost: 18_000)
        )

        XCTAssertEqual(product.balance, Quantity(thousandths: 12_500))
        XCTAssertTrue(product.hasMovements)
        XCTAssertEqual(product.lastCost, Money(rupiah: 18_000))
        XCTAssertEqual(product.costSource, .opening)

        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.count, 1)
        let opening = try XCTUnwrap(movements.first)
        XCTAssertEqual(opening.kind, .opening)
        XCTAssertEqual(opening.quantityDelta, Quantity(thousandths: 12_500))
        XCTAssertEqual(opening.balanceBefore, .zero)
        XCTAssertEqual(opening.balanceAfter, Quantity(thousandths: 12_500))
        XCTAssertEqual(opening.unitCost, Money(rupiah: 18_000))

        let connection = try database.rawConnection()
        defer { connection.close() }
        let row = try connection.scalarInt(
            "SELECT quantity_thousandths FROM stock_balance WHERE product_id = '\(product.id.uuidString)'"
        )
        XCTAssertEqual(row, 12_500)
        await store.close()
    }

    func testZeroOpeningBalanceStoresNoMovement() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(draft(opening: .zero))

        XCTAssertEqual(product.balance, .zero)
        XCTAssertFalse(product.hasMovements)
        let movements = try await store.stockMovements(productID: product.id)
        XCTAssertEqual(movements.count, 0)
        await store.close()
        _ = database
    }

    func testHistoryKeepsItsSnapshotAfterRenameAndReprice() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(
            draft(opening: Quantity(thousandths: 3_000), openingCost: 10_000)
        )
        let initialMovements = try await store.stockMovements(productID: product.id)
        let before = try XCTUnwrap(initialMovements.first)

        var update = draft(name: "Nama Baru", price: 99_000)
        update.id = product.id
        update.barcode = nil
        _ = try await store.updateProduct(update)

        let laterMovements = try await store.stockMovements(productID: product.id)
        let after = try XCTUnwrap(laterMovements.first)
        XCTAssertEqual(after, before, "movement rows keep their posted facts")
        XCTAssertEqual(after.unitCost, Money(rupiah: 10_000))
        await store.close()
        _ = database
    }

    func testBaseUnitChangeIsRefusedWithHistory() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(
            draft(opening: Quantity(thousandths: 1_000))
        )

        var update = draft()
        update.id = product.id
        update.baseUnitLabel = "kg"
        do {
            _ = try await store.updateProduct(update)
            XCTFail("changing the base unit with stock history must fail")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }
        await store.close()
        _ = database
    }

    func testArchivedProductStaysOutOfTheActiveList() async throws {
        let (database, store) = try await makeStoreWithShop()
        let kept = try await store.createProduct(draft(name: "Kopi", barcode: "1"))
        let dropped = try await store.createProduct(draft(name: "Teh", barcode: "2"))
        try await store.archiveProduct(id: dropped.id)

        let active = try await store.listProducts(ProductQuery())
        XCTAssertEqual(active.map(\.id), [kept.id])

        let all = try await store.listProducts(ProductQuery(filter: .all))
        XCTAssertEqual(all.count, 2)
        await store.close()
        _ = database
    }

    func testInvalidDraftIsRejectedBeforeWriting() async throws {
        let (database, store) = try await makeStoreWithShop()

        do {
            _ = try await store.createProduct(draft(name: "   "))
            XCTFail("an empty name must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .invalidValue("Nama produk wajib diisi."))
        }

        do {
            _ = try await store.createProduct(draft(price: -1))
            XCTFail("a negative price must be rejected")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }

        do {
            _ = try await store.createProduct(draft(barcode: "89 91"))
            XCTFail("a barcode with inner whitespace must be rejected")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }

        let stored = try await store.listProducts(ProductQuery())
        XCTAssertEqual(stored.count, 0)
        await store.close()
        _ = database
    }

    func testCatalogNeedsAShop() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        do {
            _ = try await store.createProduct(draft())
            XCTFail("the shop profile must exist first")
        } catch let error as StoreError {
            XCTAssertEqual(error, .shopNotConfigured)
        }
        await store.close()
    }

    func testUnknownProductIsReported() async throws {
        let (database, store) = try await makeStoreWithShop()
        var update = draft()
        update.id = UUID()
        do {
            _ = try await store.updateProduct(update)
            XCTFail("updating a missing product must fail")
        } catch let error as StoreError {
            XCTAssertEqual(error, .productNotFound)
        }
        await store.close()
        _ = database
    }

    func testEditingTheBarcodeFreesTheOldCode() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(draft(barcode: "111"))

        var update = draft()
        update.id = product.id
        update.barcode = "222"
        let updated = try await store.updateProduct(update)
        XCTAssertEqual(updated.barcode, "222")

        let oldCode = try await store.listProducts(ProductQuery(search: "111"))
        XCTAssertEqual(oldCode.count, 0)
        let newCode = try await store.listProducts(ProductQuery(search: "222"))
        XCTAssertEqual(newCode.map(\.id), [product.id])

        // The released code is free for a different product.
        let other = try await store.createProduct(draft(name: "Produk Lain", barcode: "111"))
        XCTAssertEqual(other.barcode, "111")
        await store.close()
        _ = database
    }

    func testRemovingTheBarcodeFreesTheCode() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(draft(barcode: "333"))

        var update = draft()
        update.id = product.id
        update.barcode = nil
        let updated = try await store.updateProduct(update)
        XCTAssertNil(updated.barcode)

        let other = try await store.createProduct(draft(name: "Produk Lain", barcode: "333"))
        XCTAssertEqual(other.barcode, "333")
        await store.close()
        _ = database
    }

    func testUpdatingToAnotherProductsBarcodeIsRejected() async throws {
        let (database, store) = try await makeStoreWithShop()
        _ = try await store.createProduct(draft(name: "Produk A", barcode: "444"))
        let second = try await store.createProduct(draft(name: "Produk B", barcode: "555"))

        var update = draft(name: "Produk B")
        update.id = second.id
        update.barcode = "444"
        do {
            _ = try await store.updateProduct(update)
            XCTFail("an active duplicate barcode must be rejected on update")
        } catch let error as StoreError {
            XCTAssertEqual(error, .duplicateBarcode("444"))
        }

        // The failed update leaves the previous code in place.
        let stored = try await store.product(id: second.id)
        XCTAssertEqual(stored?.barcode, "555")
        await store.close()
        _ = database
    }

    func testArchivedProductCannotBeEdited() async throws {
        let (database, store) = try await makeStoreWithShop()
        let product = try await store.createProduct(draft())
        try await store.archiveProduct(id: product.id)

        var update = draft(name: "Nama Baru")
        update.id = product.id
        do {
            _ = try await store.updateProduct(update)
            XCTFail("an archived product must be restored before editing")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                return XCTFail("unexpected error \(error)")
            }
        }

        let stored = try await store.product(id: product.id)
        XCTAssertEqual(stored?.name, "Kopi Bubuk")
        await store.close()
        _ = database
    }

    func testConcurrentCreatesKeepBarcodesUnique() async throws {
        let (database, store) = try await makeStoreWithShop()
        let attempts = 24

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<attempts {
                group.addTask {
                    let draft = ProductDraft(
                        name: "Produk \(index)",
                        baseUnitLabel: "bungkus",
                        sellingPriceRupiah: 1_000,
                        barcode: "00123"
                    )
                    do {
                        _ = try await store.createProduct(draft)
                    } catch let error as StoreError {
                        guard case .duplicateBarcode = error else { throw error }
                    }
                }
            }
            try await group.waitForAll()
        }

        let products = try await store.listProducts(ProductQuery())
        XCTAssertEqual(products.count, 1, "exactly one active owner of the code survives")
        await store.close()
        _ = database
    }
}
