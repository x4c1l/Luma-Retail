import XCTest
import LumaDomain
@testable import LumaStore

/// RPT-02 / story 4.2: the estimated gross profit behind Beranda and Penjualan.
///
/// The estimate is discounted line revenue, before PPN, less the cost captured
/// on that line at sale time. These tests pin the PRD fixture, the difference
/// between a computed zero and an unknown cost, the coverage words a mixed
/// window needs, and the void rules that already govern the money totals.
final class GrossProfitTests: XCTestCase {
    // MARK: - Fixtures

    private func makeStore(
        ppnRateBasisPoints: Int = 0
    ) async throws -> (TestDatabase, LumaStore) {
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
        return (database, store)
    }

    /// A product with opening stock and, when given, a cost per base unit.
    @discardableResult
    private func product(
        _ store: LumaStore,
        name: String,
        price: Int64,
        cost: Int64?,
        unitLabel: String = "bungkus",
        increment: Int64 = 1_000,
        opening: Int64 = 100_000
    ) async throws -> Product {
        try await store.createProduct(
            ProductDraft(
                name: name,
                baseUnitLabel: unitLabel,
                baseIncrement: Quantity(thousandths: increment),
                sellingPriceRupiah: price,
                openingQuantity: Quantity(thousandths: opening),
                openingCostRupiah: cost
            )
        )
    }

    @discardableResult
    private func sell(
        _ store: LumaStore,
        _ lines: [(product: Product, quantity: Int64)],
        method: PaymentMethod = .cash
    ) async throws -> Sale {
        for line in lines {
            _ = try await store.addToCart(
                productID: line.product.id,
                quantityThousandths: line.quantity
            )
        }
        return try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: method)
        )
    }

    private func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func void(
        _ store: LumaStore,
        sale: Sale,
        at date: Date
    ) async throws {
        _ = try await store.voidSale(
            VoidSaleRequest(
                saleID: sale.id,
                operationKey: UUID(),
                reason: "Pembeli batal",
                voidedAt: date
            )
        )
    }

    // MARK: - The PRD fixture

    func testKnownAndUnknownCostsFollowThePRDFixture() async throws {
        let (_, store) = try await makeStore()
        let known = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let unknown = try await product(store, name: "Gula Aren", price: 5_000, cost: nil)

        let sale = try await sell(store, [(known, 1_000), (unknown, 1_000)])
        let day = try await store.salesDay(sale.businessDate)

        // Sales keep both lines; the estimate leaves the uncosted one out.
        XCTAssertEqual(day.netSales, Money(rupiah: 14_000))
        XCTAssertEqual(day.grossProfit.amount, Money(rupiah: 3_000))
        XCTAssertEqual(day.grossProfit.eligibleProductCount, 2)
        XCTAssertEqual(day.grossProfit.costedProductCount, 1)
        XCTAssertFalse(day.grossProfit.isFullyCovered)
        XCTAssertFalse(day.grossProfit.hasMixedLineCoverage)
        XCTAssertEqual(
            day.grossProfit.coverageText,
            "Harga modal tercatat untuk 1 dari 2 produk terjual."
        )
        XCTAssertNil(day.grossProfit.noteText)
        await store.close()
    }

    func testFullCoverageShowsTheAmountAlone() async throws {
        let (_, store) = try await makeStore()
        let first = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let second = try await product(store, name: "Gula Aren", price: 5_000, cost: 2_000)

        let sale = try await sell(store, [(first, 1_000), (second, 1_000)])
        let day = try await store.salesDay(sale.businessDate)

        XCTAssertEqual(day.netSales, Money(rupiah: 14_000))
        XCTAssertEqual(day.grossProfit.amount, Money(rupiah: 6_000))
        XCTAssertTrue(day.grossProfit.isFullyCovered)
        XCTAssertNil(day.grossProfit.coverageText, "full coverage shows no sentence")
        XCTAssertNil(day.grossProfit.noteText)
        await store.close()
    }

    // MARK: - Zero is not unknown

    func testExplicitZeroCostIsAnAmountAndAnEmptyDayIsNotZeroProfit() async throws {
        let (_, store) = try await makeStore()
        let free = try await product(store, name: "Sampel Kopi", price: 5_000, cost: 0)

        let sale = try await sell(store, [(free, 1_000)])
        let soldDay = try await store.salesDay(sale.businessDate)
        XCTAssertEqual(
            soldDay.grossProfit.amount,
            Money(rupiah: 5_000),
            "an explicit cost of zero is recorded, so profit equals revenue"
        )
        XCTAssertTrue(soldDay.grossProfit.isFullyCovered)

        // A day with no eligible line at all is not a day of zero profit.
        let quietDay = try await store.salesDay("2026-11-30")
        XCTAssertTrue(quietDay.isQuiet)
        XCTAssertNil(quietDay.grossProfit.amount)
        XCTAssertFalse(quietDay.grossProfit.hasEligibleLines)
        XCTAssertEqual(
            quietDay.grossProfit.noteText,
            "Belum ada penjualan di periode ini."
        )
        XCTAssertNotEqual(quietDay.grossProfit.amount, Money.zero)

        // A sale whose line has no cost is eligible but unknown, not zero.
        let (_, other) = try await makeStore()
        let uncosted = try await product(other, name: "Teh Celup", price: 5_000, cost: nil)
        let otherSale = try await sell(other, [(uncosted, 1_000)])
        let unknownDay = try await other.salesDay(otherSale.businessDate)
        XCTAssertTrue(unknownDay.grossProfit.hasEligibleLines)
        XCTAssertTrue(unknownDay.grossProfit.hasNoRecordedCost)
        XCTAssertNil(unknownDay.grossProfit.amount)
        XCTAssertEqual(
            unknownDay.grossProfit.noteText,
            "Harga modal belum tercatat."
        )

        await store.close()
        await other.close()
    }

    // MARK: - Discount and PPN

    func testDiscountedLineRevenueBeforePPNDrivesTheEstimate() async throws {
        let (_, store) = try await makeStore(ppnRateBasisPoints: 1_100)
        let product = try await product(store, name: "Kopi Bubuk", price: 10_000, cost: 6_000)

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_000)
        _ = try await store.setCartDiscount(.percent(basisPoints: 1_000))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.total, Money(rupiah: 9_990), "11% PPN on the Rp9.000 base")

        let day = try await store.salesDay(sale.businessDate)
        XCTAssertEqual(day.netSales, Money(rupiah: 9_000), "recorded payment is not revenue")
        XCTAssertEqual(day.recordedTotal, Money(rupiah: 9_990))
        XCTAssertEqual(
            day.grossProfit.amount,
            Money(rupiah: 3_000),
            "Rp9.000 after the Rp1.000 discount, minus Rp6.000 cost"
        )
        XCTAssertTrue(day.grossProfit.isFullyCovered, "PPN never enters the estimate")
        await store.close()
    }

    func testDiscountAllocationDecidesEachLineRevenue() async throws {
        let (_, store) = try await makeStore()
        let first = try await product(store, name: "Kopi Bubuk", price: 10_000, cost: 6_000)
        let second = try await product(store, name: "Gula Aren", price: 5_000, cost: 1_000)

        _ = try await store.addToCart(productID: first.id, quantityThousandths: 1_000)
        _ = try await store.addToCart(productID: second.id, quantityThousandths: 1_000)
        // Rp1.500 of Rp15.000: Rp1.000 to the first line, Rp500 to the second.
        _ = try await store.setCartDiscount(.amount(Money(rupiah: 1_500)))
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )

        let stored = try XCTUnwrap(sale.lines.first)
        XCTAssertEqual(stored.allocatedDiscount, Money(rupiah: 1_000))

        let day = try await store.salesDay(sale.businessDate)
        XCTAssertEqual(day.netSales, Money(rupiah: 13_500))
        // (10.000 - 1.000 - 6.000) + (5.000 - 500 - 1.000) = 3.000 + 3.500
        XCTAssertEqual(day.grossProfit.amount, Money(rupiah: 6_500))
        await store.close()
    }

    // MARK: - Snapshot, quantities and coverage

    func testLaterCostAndPriceChangesDoNotRewriteAnOldEstimate() async throws {
        let (_, store) = try await makeStore()
        let product = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let sale = try await sell(store, [(product, 1_000)])
        let bought = try await store.salesDay(sale.businessDate)
        XCTAssertEqual(bought.grossProfit.amount, Money(rupiah: 3_000))

        // A later receipt at a higher price updates future costs only.
        let units = try await store.units(productID: product.id)
        let baseUnit = try XCTUnwrap(units.first(where: \.isBase))
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: product.id,
                unitID: baseUnit.id,
                quantityThousandths: 10_000,
                costPerUnitRupiah: 9_000
            )
        )
        _ = try await store.updateProduct(
            ProductDraft(
                id: product.id,
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 12_000,
                lastCostRupiah: 9_000,
                costSource: .manual
            )
        )

        let reread = try await store.salesDay(sale.businessDate)
        XCTAssertEqual(
            reread.grossProfit.amount,
            Money(rupiah: 3_000),
            "the line keeps the cost and price captured when it was sold"
        )
        await store.close()
    }

    func testFractionalAndAlternateQuantitiesUseBaseCostPerLine() async throws {
        let (_, store) = try await makeStore()
        let product = try await product(
            store,
            name: "Kopi Bubuk",
            price: 10_000,
            cost: 6_000,
            unitLabel: "kg",
            increment: 100
        )
        let box = try await store.createUnit(
            UnitDraft(
                productID: product.id,
                label: "dus",
                factor: Quantity(thousandths: 10_000),
                sellingPriceRupiah: 100_000
            )
        )

        _ = try await store.addToCart(productID: product.id, quantityThousandths: 1_500)
        _ = try await store.addToCart(
            productID: product.id,
            unitID: box.id,
            quantityThousandths: 1_000
        )
        let sale = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .cash)
        )
        XCTAssertEqual(sale.lines.count, 2, "one product, two selling units")

        let day = try await store.salesDay(sale.businessDate)
        // 1,5 kg: 15.000 revenue − 9.000 cost; 1 dus = 10 kg: 100.000 − 60.000.
        XCTAssertEqual(day.netSales, Money(rupiah: 115_000))
        XCTAssertEqual(day.grossProfit.amount, Money(rupiah: 46_000))
        XCTAssertEqual(
            day.grossProfit.eligibleProductCount,
            1,
            "coverage counts products, not lines or units"
        )
        XCTAssertTrue(day.grossProfit.isFullyCovered)
        await store.close()
    }

    func testOneProductWithMixedLinesIsCalledOut() async throws {
        let (_, store) = try await makeStore()
        let product = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: nil)

        let beforeCost = try await sell(store, [(product, 1_000)])
        _ = try await store.updateProduct(
            ProductDraft(
                id: product.id,
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 9_000,
                lastCostRupiah: 6_000,
                costSource: .manual
            )
        )
        let afterCost = try await sell(store, [(product, 1_000)])
        XCTAssertEqual(beforeCost.businessDate, afterCost.businessDate)

        let day = try await store.salesDay(afterCost.businessDate)
        XCTAssertEqual(day.netSales, Money(rupiah: 18_000), "both lines stay in sales")
        XCTAssertEqual(day.grossProfit.amount, Money(rupiah: 3_000))
        XCTAssertTrue(day.grossProfit.hasMixedLineCoverage)
        XCTAssertFalse(day.grossProfit.isFullyCovered)
        XCTAssertEqual(day.grossProfit.costedProductCount, 0)
        XCTAssertEqual(
            day.grossProfit.coverageText,
            "Harga modal tercatat untuk 0 dari 1 produk terjual."
        )
        XCTAssertEqual(
            day.grossProfit.noteText,
            "Sebagian transaksi memiliki harga modal."
        )
        await store.close()
    }

    // MARK: - Voids

    func testSameDayVoidLeavesAComputedZeroNotAnUnknown() async throws {
        let (_, store) = try await makeStore()
        let product = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let sale = try await sell(store, [(product, 1_000)])
        try await void(store, sale: sale, at: Date())

        let day = try await store.salesDay(sale.businessDate)
        XCTAssertEqual(day.netSales, .zero)
        XCTAssertEqual(day.grossProfit.amount, Money.zero)
        XCTAssertTrue(day.grossProfit.hasEligibleLines)
        XCTAssertTrue(day.grossProfit.isFullyCovered, "the reversal carries its cost too")
        await store.close()
    }

    func testVoidOnlyDayReversesTheEstimateOnItsOwnDay() async throws {
        let (_, store) = try await makeStore()
        let product = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let sale = try await sell(store, [(product, 1_000)])
        let paidDay = sale.businessDate

        let voidedAt = Date().addingTimeInterval(86_400)
        try await void(store, sale: sale, at: voidedAt)
        let voidDayKey = dayKey(voidedAt)
        XCTAssertNotEqual(voidDayKey, paidDay)

        let paid = try await store.salesDay(paidDay)
        XCTAssertEqual(paid.grossProfit.amount, Money(rupiah: 3_000))

        let reversed = try await store.salesDay(voidDayKey)
        XCTAssertTrue(reversed.isVoidOnly)
        XCTAssertEqual(reversed.grossProfit.amount, Money(rupiah: -3_000))
        XCTAssertTrue(reversed.grossProfit.isReversalOnly)
        XCTAssertTrue(reversed.grossProfit.isFullyCovered)
        XCTAssertNil(reversed.grossProfit.coverageText)
        await store.close()
    }

    func testVoidOnlyDayWithMixedCoverageNamesTheCancellation() async throws {
        let (_, store) = try await makeStore()
        let known = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let unknown = try await product(store, name: "Gula Aren", price: 5_000, cost: nil)
        let sale = try await sell(store, [(known, 1_000), (unknown, 1_000)])

        let voidedAt = Date().addingTimeInterval(86_400)
        try await void(store, sale: sale, at: voidedAt)

        let reversed = try await store.salesDay(dayKey(voidedAt))
        XCTAssertEqual(reversed.grossProfit.amount, Money(rupiah: -3_000))
        XCTAssertEqual(
            reversed.grossProfit.coverageText,
            "Harga modal tercatat untuk 1 dari 2 produk dalam pembatalan."
        )
        XCTAssertNil(reversed.grossProfit.noteText)
        await store.close()
    }

    func testVoidOnlyDayWithoutAnyCostIsUnknownNotZero() async throws {
        let (_, store) = try await makeStore()
        let first = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: nil)
        let second = try await product(store, name: "Gula Aren", price: 5_000, cost: nil)
        let sale = try await sell(store, [(first, 1_000), (second, 1_000)])

        let voidedAt = Date().addingTimeInterval(86_400)
        try await void(store, sale: sale, at: voidedAt)

        let reversed = try await store.salesDay(dayKey(voidedAt))
        XCTAssertTrue(reversed.isVoidOnly)
        XCTAssertNil(reversed.grossProfit.amount)
        XCTAssertTrue(reversed.grossProfit.hasNoRecordedCost)
        XCTAssertEqual(
            reversed.grossProfit.noteText,
            "Harga modal belum tercatat."
        )
        await store.close()
    }

    // MARK: - One answer for both screens

    func testBerandaAndPenjualanTodayShareTheEstimate() async throws {
        let (_, store) = try await makeStore()
        let known = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let unknown = try await product(store, name: "Gula Aren", price: 5_000, cost: nil)
        _ = try await sell(store, [(known, 1_000), (unknown, 1_000)])

        let today = try await store.todaysSalesDay()
        let range = try await store.salesPeriodRange(.today)
        let summary = try await store.salesSummary(range)

        XCTAssertEqual(today.grossProfit, summary.grossProfit)
        XCTAssertEqual(today.netSales, summary.netSales)
        XCTAssertEqual(summary.cardDay.grossProfit, today.grossProfit)
        await store.close()
    }

    func testSearchNarrowsRowsAndLeavesTheEstimateUntouched() async throws {
        let (_, store) = try await makeStore()
        let known = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let unknown = try await product(store, name: "Gula Aren", price: 5_000, cost: nil)
        _ = try await sell(store, [(known, 1_000), (unknown, 1_000)])

        let range = try await store.salesPeriodRange(.today)
        let before = try await store.salesSummary(range)
        let noMatch = try await store.salesActivity(range, matching: "tidak ada")
        XCTAssertTrue(noMatch.isEmpty)

        let after = try await store.salesSummary(range)
        XCTAssertEqual(before.grossProfit, after.grossProfit)
        XCTAssertEqual(after.grossProfit.amount, Money(rupiah: 3_000))
        await store.close()
    }

    func testReadingTheEstimateWritesNothing() async throws {
        let (database, store) = try await makeStore()
        let product = try await product(store, name: "Kopi Bubuk", price: 9_000, cost: 6_000)
        let sale = try await sell(store, [(product, 1_000)])

        let before = try snapshot(database)
        for _ in 0..<3 {
            _ = try await store.salesDay(sale.businessDate)
            let range = try await store.salesPeriodRange(.today)
            _ = try await store.salesSummary(range)
        }
        let after = try snapshot(database)

        XCTAssertEqual(before, after, "a read never posts a sale, cost or movement")
        await store.close()
    }

    /// Row counts plus the stock balances, as text so the comparison is exact.
    private func snapshot(_ database: TestDatabase) throws -> [String] {
        let connection = try database.rawConnection()
        defer { connection.close() }
        let statement = try connection.prepare("""
            SELECT
                (SELECT COUNT(*) FROM sale),
                (SELECT COUNT(*) FROM sale_line),
                (SELECT COUNT(*) FROM sale_void),
                (SELECT COUNT(*) FROM stock_movement),
                (SELECT COALESCE(SUM(quantity_thousandths), 0) FROM stock_balance),
                (SELECT COALESCE(SUM(last_cost_rupiah), 0) FROM product)
            """)
        guard try statement.step() else { return [] }
        return (0..<6).map { String(statement.columnInt64(Int32($0))) }
    }
}
