import XCTest
import LumaDomain
@testable import LumaStore

/// D04 Beranda readiness tests covering empty catalog, archived-only catalog,
/// ready-for-first-sale (with open cart), active shop transitions, zero-today
/// historical sales, voided transactions, loading/error isolation, and stale
/// out-of-order read tickets.
final class HomeJourneyBoardTests: XCTestCase {
    private func product(name: String, isActive: Bool) -> ProductSummary {
        ProductSummary(
            id: UUID(),
            name: name,
            sellingPrice: Money(rupiah: 5_000),
            balance: Quantity(thousandths: 10_000),
            baseUnitID: UUID(),
            baseUnitLabel: "pcs",
            baseIncrement: .one,
            isActive: isActive,
            barcode: nil
        )
    }

    private func quietDay(_ date: String = "2026-12-02") -> SalesDay {
        SalesDay(
            businessDate: date,
            netSales: .zero,
            cashTotal: .zero,
            qrisTotal: .zero,
            saleCount: 0,
            voids: []
        )
    }

    private func summary(status: SaleStatus = .paid) -> SaleSummary {
        SaleSummary(
            id: UUID(),
            reference: "LR-20261201-0001",
            occurredAt: Date(timeIntervalSince1970: 1_733_000_000),
            total: Money(rupiah: 5_000),
            method: .cash,
            status: status
        )
    }

    func testUnreadAndLoadingStatesNeverGuessOnboardingActions() {
        var board = HomeJourneyBoard()
        XCTAssertEqual(board.stage, .checking)

        _ = board.beginCatalogRead()
        _ = board.beginSalesRead()
        XCTAssertEqual(board.stage, .checking)

        // Pure static resolution stays `.checking` while either source is idle/loading.
        XCTAssertEqual(
            HomeJourneyBoard.resolve(
                catalog: .loaded(activeProductCount: 2, archivedProductCount: 0),
                sales: .loading
            ),
            .checking
        )
        XCTAssertEqual(
            HomeJourneyBoard.resolve(
                catalog: .loading,
                sales: .loaded(hasRecordedSales: false)
            ),
            .checking
        )
    }

    func testFailuresShowFailedStageInsteadOfEmptyOrFirstSaleAndRecoverOnRetry() {
        var board = HomeJourneyBoard()
        let cat1 = board.beginCatalogRead()
        XCTAssertTrue(board.failCatalogRead(cat1, message: "Daftar produk gagal dimuat. Coba lagi."))
        XCTAssertEqual(board.stage, .failed("Daftar produk gagal dimuat. Coba lagi."))

        // Starting retry clears prior terminal failure into `.checking`, then recovers.
        let cat2 = board.beginCatalogRead()
        XCTAssertEqual(board.stage, .checking)
        XCTAssertTrue(board.finishCatalogRead(cat2, products: [product(name: "Kopi", isActive: true)]))

        let sales1 = board.beginSalesRead()
        XCTAssertTrue(board.failSalesRead(sales1, message: "Daftar penjualan gagal dimuat. Coba lagi."))
        XCTAssertEqual(board.stage, .failed("Daftar penjualan gagal dimuat. Coba lagi."))

        let sales2 = board.beginSalesRead()
        XCTAssertEqual(board.stage, .checking)
        XCTAssertTrue(board.finishSalesRead(sales2, recentSales: [], today: quietDay()))
        XCTAssertEqual(board.stage, .readyForFirstSale(activeProductCount: 1))
    }

    func testStaleTicketsCannotOverwriteNewerCatalogOrSalesResults() {
        var board = HomeJourneyBoard()
        let oldCat = board.beginCatalogRead()
        let newCat = board.beginCatalogRead()
        let oldSales = board.beginSalesRead()
        let newSales = board.beginSalesRead()

        XCTAssertTrue(board.finishCatalogRead(newCat, products: [product(name: "Teh", isActive: true)]))
        XCTAssertFalse(board.finishCatalogRead(oldCat, products: []))

        XCTAssertTrue(board.finishSalesRead(newSales, recentSales: [summary()], today: quietDay()))
        XCTAssertFalse(board.finishSalesRead(oldSales, recentSales: [], today: quietDay()))

        XCTAssertEqual(board.stage, .activeShop)
    }

    func testArchivedOnlyCatalogStillTriggersNeedsFirstProductAndBackgroundRefreshDoesNotFlicker() {
        var board = HomeJourneyBoard()
        let cat1 = board.beginCatalogRead()
        let sales1 = board.beginSalesRead()
        XCTAssertTrue(board.finishCatalogRead(cat1, products: [product(name: "Lama", isActive: false)]))
        XCTAssertTrue(board.finishSalesRead(sales1, recentSales: [summary(status: .voided)], today: quietDay()))
        XCTAssertEqual(board.stage, .needsFirstProduct(archivedProductCount: 1))

        // Restoring/adding a product transitions immediately to `.activeShop` when history exists,
        // without flickering through `.checking` while a background refresh is running.
        let cat2 = board.beginCatalogRead()
        XCTAssertEqual(board.stage, .needsFirstProduct(archivedProductCount: 1))
        XCTAssertTrue(board.finishCatalogRead(cat2, products: [product(name: "Baru", isActive: true)]))
        XCTAssertEqual(board.stage, .activeShop)
    }

    func testZeroTodayVsPriorDayHistoryAndVoidedSaleRemainsActiveShop() {
        // Prior day had 1 sale; today is Rp0 and quiet -> still activeShop, NOT readyForFirstSale.
        XCTAssertEqual(
            HomeJourneyBoard.resolve(
                catalog: .loaded(activeProductCount: 3, archivedProductCount: 0),
                sales: .loaded(hasRecordedSales: true)
            ),
            .activeShop
        )

        var board = HomeJourneyBoard()
        let cat = board.beginCatalogRead()
        let sales = board.beginSalesRead()
        _ = board.finishCatalogRead(cat, products: [product(name: "Kopi", isActive: true)])
        _ = board.finishSalesRead(sales, recentSales: [summary(status: .voided)], today: quietDay())
        XCTAssertEqual(board.stage, .activeShop)
    }

    func testRealStoreJourneyFromEmptyCatalogThroughArchiveFirstCartSaleBackdatedZeroTodayAndVoid() async throws {
        let db = try makeTestDatabase()
        let store = try db.open()
        try await store.saveShop(try makeShop(name: "Toko Berkah"))

        var board = HomeJourneyBoard()

        // 1. Fresh store: zero products, zero sales -> needsFirstProduct(archived: 0).
        let cat1 = board.beginCatalogRead()
        let sales1 = board.beginSalesRead()
        let all1 = try await store.listProducts(ProductQuery(search: "", filter: .all))
        let recent1 = try await store.recentSales(limit: 50)
        let today1 = try await store.todaysSalesDay()
        XCTAssertTrue(board.finishCatalogRead(cat1, products: all1))
        XCTAssertTrue(board.finishSalesRead(sales1, recentSales: recent1, today: today1))
        XCTAssertEqual(board.stage, .needsFirstProduct(archivedProductCount: 0))

        // 2. Owner adds first product via D07 -> transitions immediately to readyForFirstSale.
        let kopi = try await store.createProduct(
            ProductDraft(
                name: "Kopi Sachet",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 2_000,
                openingQuantity: Quantity(thousandths: 10_000),
                openingCostRupiah: 1_200
            )
        )
        let cat2 = board.beginCatalogRead()
        let all2 = try await store.listProducts(ProductQuery(search: "", filter: .all))
        XCTAssertTrue(board.finishCatalogRead(cat2, products: all2))
        XCTAssertEqual(board.stage, .readyForFirstSale(activeProductCount: 1))

        // 3. Archiving that sole active product leaves only archived catalog -> back to needsFirstProduct(archived: 1).
        try await store.archiveProduct(id: kopi.id)
        let cat3 = board.beginCatalogRead()
        let all3 = try await store.listProducts(ProductQuery(search: "", filter: .all))
        XCTAssertTrue(board.finishCatalogRead(cat3, products: all3))
        XCTAssertEqual(board.stage, .needsFirstProduct(archivedProductCount: 1))

        // 4. Restoring makes it sellable again -> readyForFirstSale(active: 1).
        try await store.restoreProduct(id: kopi.id)
        let cat4 = board.beginCatalogRead()
        let all4 = try await store.listProducts(ProductQuery(search: "", filter: .all))
        XCTAssertTrue(board.finishCatalogRead(cat4, products: all4))
        XCTAssertEqual(board.stage, .readyForFirstSale(activeProductCount: 1))

        // 5. Adding item to the single active CartStore before checkout keeps stage in readyForFirstSale.
        let cartBeforeCheckout = try await store.addToCart(productID: kopi.id, quantityThousandths: 2_000)
        XCTAssertEqual(cartBeforeCheckout.lines.count, 1)
        XCTAssertEqual(board.stage, .readyForFirstSale(activeProductCount: 1))

        // 6. Completing first checkout switches Beranda cleanly to activeShop.
        let committed = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        let sales2 = board.beginSalesRead()
        let recent2 = try await store.recentSales(limit: 50)
        let today2 = try await store.todaysSalesDay()
        XCTAssertTrue(board.finishSalesRead(sales2, recentSales: recent2, today: today2))
        XCTAssertEqual(today2.saleCount, 1)
        XCTAssertEqual(today2.netSales, Money(rupiah: 4_000))
        XCTAssertEqual(board.stage, .activeShop)

        // 7. Backdate the committed sale to an earlier day so today has zero sales (`isQuiet == true`),
        // verifying store history keeps Beranda in activeShop (never regresses to Buat penjualan pertama).
        let raw = try db.rawConnection()
        try raw.execute("""
            UPDATE sale
            SET business_date = '2000-01-01', occurred_at_ms = 946684800000
            WHERE id = '\(committed.id.uuidString)';
            UPDATE payment
            SET occurred_at_ms = 946684800000
            WHERE sale_id = '\(committed.id.uuidString)';
            """)
        let sales3 = board.beginSalesRead()
        let recent3 = try await store.recentSales(limit: 50)
        let today3 = try await store.todaysSalesDay()
        XCTAssertTrue(today3.isQuiet)
        XCTAssertEqual(today3.saleCount, 0)
        XCTAssertEqual(recent3.count, 1)
        XCTAssertTrue(board.finishSalesRead(sales3, recentSales: recent3, today: today3))
        XCTAssertEqual(board.stage, .activeShop)

        // 8. Voiding that historical sale today marks today as void-only (`isVoidOnly == true`),
        // and Beranda still distinguishes recorded/voided history as activeShop.
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: committed.id, operationKey: UUID(), reason: "Salah input tes")
        )
        let sales4 = board.beginSalesRead()
        let recent4 = try await store.recentSales(limit: 50)
        let today4 = try await store.todaysSalesDay()
        XCTAssertTrue(today4.isVoidOnly)
        XCTAssertEqual(recent4.first?.status, .voided)
        XCTAssertTrue(board.finishSalesRead(sales4, recentSales: recent4, today: today4))
        XCTAssertEqual(board.stage, .activeShop)
    }

    func testFirstSaleHelperTextDistinguishesEmptyAndNonEmptyCartAndSurvivesRelaunch() async throws {
        XCTAssertEqual(
            HomeJourneyBoard.firstSaleHelperText(activeProductCount: 2, cartLineCount: 0),
            "2 produk aktif siap dijual. Masukkan barang ke keranjang untuk mencatat penjualan pertama."
        )
        XCTAssertEqual(
            HomeJourneyBoard.firstSaleHelperText(activeProductCount: 2, cartLineCount: 1),
            "Ada 1 baris di keranjang aktif. Lanjutkan untuk menyelesaikan penjualan pertama."
        )

        let db = try makeTestDatabase()
        do {
            let store = try db.open()
            try await store.saveShop(try makeShop(name: "Toko Rintis"))
            let coffee = try await store.createProduct(
                ProductDraft(
                    name: "Kopi",
                    baseUnitLabel: "bungkus",
                    sellingPriceRupiah: 2_500,
                    openingQuantity: Quantity(thousandths: 10_000)
                )
            )
            let sugar = try await store.createProduct(
                ProductDraft(
                    name: "Gula",
                    baseUnitLabel: "kg",
                    sellingPriceRupiah: 12_000,
                    openingQuantity: Quantity(thousandths: 5_000)
                )
            )
            let initialDraft = try await store.addToCart(productID: coffee.id, quantityThousandths: 1_000)
            let updatedDraft = try await store.addToCart(productID: sugar.id, quantityThousandths: 1_000)
            XCTAssertEqual(updatedDraft.id, initialDraft.id)
            XCTAssertEqual(updatedDraft.lines.count, 2)
        }

        // Simulate app relaunch against the same single SQLite cart row before any sale exists.
        let reopenedStore = try db.open()
        let reloadedCart = try await reopenedStore.currentCart()
        XCTAssertEqual(reloadedCart.lines.count, 2)
        let activeProducts = try await reopenedStore.listProducts(ProductQuery(search: "", filter: .all))
        let recentSales = try await reopenedStore.recentSales(limit: 50)
        let today = try await reopenedStore.todaysSalesDay()

        var board = HomeJourneyBoard()
        let cat = board.beginCatalogRead()
        let sales = board.beginSalesRead()
        XCTAssertTrue(board.finishCatalogRead(cat, products: activeProducts))
        XCTAssertTrue(board.finishSalesRead(sales, recentSales: recentSales, today: today))
        XCTAssertEqual(board.stage, .readyForFirstSale(activeProductCount: 2))
        XCTAssertEqual(
            HomeJourneyBoard.firstSaleHelperText(
                activeProductCount: 2,
                cartLineCount: reloadedCart.lines.count
            ),
            "Ada 2 baris di keranjang aktif. Lanjutkan untuk menyelesaikan penjualan pertama."
        )

        // Clearing the single cart and relaunching restores the empty-cart copy.
        _ = try await reopenedStore.clearCart()
        let relaunchedEmpty = try db.open()
        let emptyCart = try await relaunchedEmpty.currentCart()
        XCTAssertTrue(emptyCart.isEmpty)
        XCTAssertEqual(
            HomeJourneyBoard.firstSaleHelperText(
                activeProductCount: 2,
                cartLineCount: emptyCart.lines.count
            ),
            "2 produk aktif siap dijual. Masukkan barang ke keranjang untuk mencatat penjualan pertama."
        )
    }
}
