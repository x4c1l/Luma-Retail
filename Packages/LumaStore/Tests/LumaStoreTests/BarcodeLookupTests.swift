import XCTest
import LumaDomain
@testable import LumaStore

/// SCN-01 and CAT-02 at the store boundary: an exact text lookup, leading zeros
/// preserved, archived products identified, and no writes on the read path.
final class BarcodeLookupTests: XCTestCase {
    private func makeStore() async throws -> (TestDatabase, LumaStore) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        return (database, store)
    }

    private func makeProduct(
        store: LumaStore,
        name: String = "Kopi Bubuk",
        barcode: String?,
        price: Int64 = 25_000
    ) async throws -> Product {
        try await store.createProduct(
            ProductDraft(
                name: name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price,
                barcode: barcode,
                openingQuantity: Quantity(thousandths: 5_000)
            )
        )
    }

    func testActiveProductIsMatchedWithLeadingZerosIntact() async throws {
        let (database, store) = try await makeStore()
        let product = try await makeProduct(store: store, barcode: "0123456789012")

        let match = try await store.matchBarcode("0123456789012")
        guard case .active(let summary) = match else {
            return XCTFail("expected an active match, got \(match)")
        }
        XCTAssertEqual(summary.id, product.id)
        XCTAssertEqual(summary.name, "Kopi Bubuk")
        XCTAssertEqual(summary.sellingPrice, Money(rupiah: 25_000))
        XCTAssertEqual(summary.baseIncrement, .one)
        XCTAssertEqual(summary.baseUnitLabel, "bungkus")
        XCTAssertEqual(summary.barcode, "0123456789012")
        await store.close()
        _ = database
    }

    func testTheLookupIsExactAndDoesNotParseTheCodeAsANumber() async throws {
        let (database, store) = try await makeStore()
        _ = try await makeProduct(store: store, barcode: "012345")

        // Dropping the leading zero must not find the product.
        guard case .unknown = try await store.matchBarcode("12345") else {
            return XCTFail("a code without its leading zero must not match")
        }
        guard case .unknown = try await store.matchBarcode("0123456") else {
            return XCTFail("a longer code must not match by prefix")
        }
        // Outer whitespace is trimmed, exactly like a manual entry.
        guard case .active = try await store.matchBarcode(" 012345\n") else {
            return XCTFail("outer whitespace must be trimmed")
        }
        await store.close()
        _ = database
    }

    func testUnknownCodeMatchesNothingAndWritesNothing() async throws {
        let (database, store) = try await makeStore()
        _ = try await makeProduct(store: store, barcode: "0896123")

        guard case .unknown = try await store.matchBarcode("9999999") else {
            return XCTFail("expected unknown")
        }

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM barcode"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_line"), 0)
        await store.close()
    }

    func testArchivedProductIsIdentifiedAndIsNotSold() async throws {
        let (database, store) = try await makeStore()
        let product = try await makeProduct(store: store, barcode: "04210005")
        try await store.archiveProduct(id: product.id)

        let match = try await store.matchBarcode("04210005")
        guard case .archived(let summary) = match else {
            return XCTFail("expected an archived match, got \(match)")
        }
        XCTAssertEqual(summary.id, product.id)
        XCTAssertFalse(summary.isActive)

        // The scan path must not add an archived product to the cart.
        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)
        await store.close()
        _ = database
    }

    func testTextCodesMatchExactly() async throws {
        let (database, store) = try await makeStore()
        _ = try await makeProduct(store: store, name: "Sabun", barcode: "ABC-128")

        guard case .active(let summary) = try await store.matchBarcode("ABC-128") else {
            return XCTFail("expected the Code 128 fixture to match")
        }
        XCTAssertEqual(summary.name, "Sabun")
        guard case .unknown = try await store.matchBarcode("abc-128") else {
            return XCTFail("codes are case sensitive text")
        }
        await store.close()
        _ = database
    }

    /// SCN-01 sale context: a matched scan adds exactly one base increment to
    /// the open cart, on one line, and a second scan grows that same line.
    func testAMatchedSaleAddsOneIncrementToTheOpenCart() async throws {
        let (database, store) = try await makeStore()
        let product = try await store.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "bungkus",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 12_000,
                barcode: "0896123",
                openingQuantity: Quantity(thousandths: 5_000)
            )
        )

        guard case .active(let summary) = try await store.matchBarcode("0896123") else {
            return XCTFail("expected an active match")
        }
        XCTAssertEqual(summary.baseIncrement, Quantity(thousandths: 500))

        var cart = try await store.addToCart(
            productID: summary.id,
            quantityThousandths: summary.baseIncrement.thousandths
        )
        XCTAssertEqual(cart.lines.count, 1)
        XCTAssertEqual(cart.lines.first?.productID, product.id)
        XCTAssertEqual(cart.lines.first?.quantity, Quantity(thousandths: 500))
        XCTAssertEqual(cart.totalQuantityThousandths, 500)
        XCTAssertEqual(cart.lines.first?.lineGross, Money(rupiah: 6_000))
        XCTAssertEqual(cart.total, Money(rupiah: 6_000))

        // A second scan of the same code grows the same line by one increment.
        cart = try await store.addToCart(
            productID: summary.id,
            quantityThousandths: summary.baseIncrement.thousandths
        )
        XCTAssertEqual(cart.lines.count, 1, "a repeat scan must not create a second line")
        XCTAssertEqual(cart.totalQuantityThousandths, 1_000)
        XCTAssertEqual(cart.total, Money(rupiah: 12_000))
        await store.close()
        _ = database
    }

    /// The match itself never writes: the cart only changes when the sale path
    /// adds the product.
    func testAMatchLeavesTheCartUntouched() async throws {
        let (database, store) = try await makeStore()
        _ = try await makeProduct(store: store, barcode: "04210005")

        _ = try await store.matchBarcode("04210005")
        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_line"), 0)
        await store.close()
    }

    func testBlankCodeIsRejected() async throws {
        let (database, store) = try await makeStore()
        do {
            _ = try await store.matchBarcode("   ")
            XCTFail("a blank code must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .invalidValue("Kode barcode kosong."))
        }
        await store.close()
        _ = database
    }
}
