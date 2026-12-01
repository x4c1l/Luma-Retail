import XCTest
import LumaDomain
@testable import LumaStore

/// LR-2.5 Part C. A committed sale must never be reported as a failed save when
/// the cart refresh after the commit fails: the sale is already in the database.
final class CheckoutRecoveryTests: XCTestCase {
    private func makeStoreWithCart() async throws -> (TestDatabase, LumaStore, Product) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 25_000,
                openingQuantity: Quantity(thousandths: 5_000),
                openingCostRupiah: 18_000
            )
        )
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: 2_000
        )
        return (database, store, product)
    }

    func testTheSaleSurvivesAFailedCartReadAfterCommit() async throws {
        let (database, store, _) = try await makeStoreWithCart()
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )

        // Simulate the refresh failing right after the commit.
        await store.close()
        var refreshFailed = false
        do {
            _ = try await store.currentCart()
        } catch {
            refreshFailed = true
        }
        XCTAssertTrue(refreshFailed, "the closed store must refuse the refresh")

        // The committed sale is intact and readable again after reopening.
        XCTAssertEqual(sale.reference.hasPrefix("LR-"), true)
        let reopened = try database.open()
        let stored = try await reopened.sale(id: sale.id)
        XCTAssertEqual(stored?.reference, sale.reference)
        XCTAssertEqual(stored?.total, sale.total)
        let cart = try await reopened.currentCart()
        XCTAssertTrue(cart.isEmpty, "the checkout cleared the cart")
        await reopened.close()
    }

    func testTheEmptiedDraftKeepsItsIdentityAndZeroTotals() {
        let id = UUID()
        let now = Date()
        let emptied = CartDraft.emptied(id: id, updatedAt: now)
        XCTAssertEqual(emptied.id, id)
        XCTAssertEqual(emptied.updatedAt, now)
        XCTAssertTrue(emptied.isEmpty)
        XCTAssertEqual(emptied.subtotal, .zero)
        XCTAssertEqual(emptied.total, .zero)
    }

    func testARetryAfterAFailedRefreshReturnsTheSameSale() async throws {
        let (database, store, _) = try await makeStoreWithCart()
        let checkoutID = UUID()
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: checkoutID, method: .cash)
        )
        let retried = try await store.checkout(
            CheckoutRequest(checkoutID: checkoutID, method: .cash)
        )
        XCTAssertEqual(retried.id, sale.id)
        XCTAssertEqual(retried.reference, sale.reference)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM sale"), 1)
        await store.close()
    }
}
