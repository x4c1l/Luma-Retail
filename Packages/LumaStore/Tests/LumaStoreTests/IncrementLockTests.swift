import XCTest
import LumaDomain
@testable import LumaStore

/// LR-2.2 finding 1: changing the base increment while a cart line exists used
/// to leave that line off-step until the owner retyped the quantity. The store
/// now refuses the increment change and keeps every other edit available.
final class IncrementLockTests: XCTestCase {
    private func makeProduct(
        store: LumaStore,
        increment: Quantity = .one
    ) async throws -> Product {
        try await store.createProduct(
            ProductDraft(
                name: "Sabun",
                baseUnitLabel: "buah",
                baseIncrement: increment,
                sellingPriceRupiah: 5_000
            )
        )
    }

    func testIncrementChangeIsRefusedWhileTheProductIsInTheCart() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await makeProduct(store: store)
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )

        let change = ProductDraft(
            id: product.id,
            name: "Sabun",
            baseUnitLabel: "buah",
            baseIncrement: Quantity(thousandths: 2_500),
            sellingPriceRupiah: 5_000
        )
        do {
            _ = try await store.updateProduct(change)
            XCTFail("the increment must not change while a cart line exists")
        } catch let error as StoreError {
            XCTAssertEqual(error, .incrementLockedByCart)
        }

        let reloaded = try await store.product(id: product.id)
        let unchanged = try XCTUnwrap(reloaded)
        XCTAssertEqual(unchanged.baseIncrement, .one)
        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.first?.quantity, Quantity(thousandths: 2_000))
        XCTAssertEqual(cart.lines.first?.increment, .one)
        await store.close()
        _ = database
    }

    func testOtherEditsStayAvailableWhileTheProductIsInTheCart() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await makeProduct(store: store)
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )

        let renameAndReprice = ProductDraft(
            id: product.id,
            name: "Sabun Wangi",
            baseUnitLabel: "buah",
            baseIncrement: .one,
            sellingPriceRupiah: 6_000
        )
        let updated = try await store.updateProduct(renameAndReprice)
        XCTAssertEqual(updated.name, "Sabun Wangi")
        XCTAssertEqual(updated.sellingPrice, Money(rupiah: 6_000))
        XCTAssertEqual(updated.baseIncrement, .one)

        let cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.first?.productName, "Sabun Wangi")
        XCTAssertEqual(cart.lines.first?.unitPrice, Money(rupiah: 5_000))
        await store.close()
        _ = database
    }

    func testIncrementChangeWorksOnceTheCartIsEmpty() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await makeProduct(store: store)
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )
        _ = try await store.clearCart()

        let change = ProductDraft(
            id: product.id,
            name: "Sabun",
            baseUnitLabel: "buah",
            baseIncrement: Quantity(thousandths: 2_500),
            sellingPriceRupiah: 5_000
        )
        let updated = try await store.updateProduct(change)
        XCTAssertEqual(updated.baseIncrement, Quantity(thousandths: 2_500))
        await store.close()
        _ = database
    }
}
