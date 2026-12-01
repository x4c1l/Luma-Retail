import XCTest
import LumaDomain
@testable import LumaStore

/// RPT-01 / story 4.1: one day of sales read the same way everywhere.
///
/// Beranda and Penjualan both read `salesDay`/`todaysSalesDay`, so these tests
/// pin the numbers that keep the two screens equal: net revenue before PPN,
/// recorded cash and QRIS apart, the completed count, and a void booked on the
/// day it happened while the paid day stays as recorded.
final class SalesReportTests: XCTestCase {
    private func makeStore(
        ppnRateBasisPoints: Int = 0,
        price: Int64 = 9_000,
        timeZoneIdentifier: String = "Asia/Jakarta"
    ) async throws -> (TestDatabase, LumaStore, Product) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(
            try Shop(
                name: "Warung Bu Sari",
                timeZoneIdentifier: timeZoneIdentifier,
                ppnEnabled: ppnRateBasisPoints > 0,
                ppnRateBasisPoints: ppnRateBasisPoints
            )
        )
        let product = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price,
                openingQuantity: Quantity(thousandths: 100_000)
            )
        )
        return (database, store, product)
    }

    private func sell(
        _ store: LumaStore,
        product: Product,
        quantityThousandths: Int64 = 1_000,
        method: PaymentMethod = .cash
    ) async throws -> Sale {
        _ = try await store.addToCart(
            productID: product.id,
            quantityThousandths: quantityThousandths
        )
        return try await store.checkout(
            CheckoutRequest(
                checkoutID: UUID(),
                method: method,
                confirmedAt: method == .qris ? Date() : nil
            )
        )
    }

    /// The shop-local `yyyy-MM-dd` key for a moment, computed independently of
    /// the store so the fixture states its own expectation.
    private func dayKey(_ date: Date, timeZoneIdentifier: String = "Asia/Jakarta") -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func testEmptyStoreReportsAZeroDay() async throws {
        let (_, store, _) = try await makeStore()
        let key = dayKey(Date())

        let day = try await store.salesDay(key)
        XCTAssertEqual(day.businessDate, key)
        XCTAssertEqual(day.saleCount, 0)
        XCTAssertEqual(day.netSales, .zero)
        XCTAssertEqual(day.cashTotal, .zero)
        XCTAssertEqual(day.qrisTotal, .zero)
        XCTAssertEqual(day.voidCount, 0)
        XCTAssertTrue(day.isQuiet)

        let today = try await store.todaysSalesDay()
        XCTAssertEqual(today, day, "the app's today is the shop-local day key")
        await store.close()
    }

    func testCashAndQRISAreSeparateAndTaxInclusive() async throws {
        let (_, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        let first = try await sell(store, product: product, method: .cash)
        let second = try await sell(store, product: product, method: .qris)
        XCTAssertEqual(first.businessDate, second.businessDate)

        let day = try await store.salesDay(first.businessDate)
        // Rp9.000 net per sale; 11% PPN adds Rp990, so the recorded payment is
        // Rp9.990 and the two payment totals exceed the item revenue.
        XCTAssertEqual(day.saleCount, 2)
        XCTAssertEqual(day.netSales, Money(rupiah: 18_000))
        XCTAssertEqual(day.cashTotal, Money(rupiah: 9_990))
        XCTAssertEqual(day.qrisTotal, Money(rupiah: 9_990))
        XCTAssertEqual(day.recordedTotal, Money(rupiah: 19_980))
        XCTAssertGreaterThan(day.recordedTotal, day.netSales)
        XCTAssertEqual(day.voidCount, 0)
        await store.close()
    }

    func testVoidPostedTomorrowReversesTomorrowAndLeavesThePaidDay() async throws {
        let (_, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        let sale = try await sell(store, product: product, method: .cash)
        let paidDay = sale.businessDate

        let voidedAt = Date().addingTimeInterval(86_400)
        _ = try await store.voidSale(
            VoidSaleRequest(
                saleID: sale.id,
                operationKey: UUID(),
                reason: "Pembeli batal",
                voidedAt: voidedAt
            )
        )

        let paid = try await store.salesDay(paidDay)
        XCTAssertEqual(paid.saleCount, 1, "the paid day stays as recorded")
        XCTAssertEqual(paid.netSales, Money(rupiah: 9_000))
        XCTAssertEqual(paid.cashTotal, Money(rupiah: 9_990))
        XCTAssertEqual(paid.voidCount, 0)

        let voidDay = try await store.salesDay(dayKey(voidedAt))
        XCTAssertEqual(voidDay.saleCount, 0)
        XCTAssertEqual(voidDay.netSales, Money(rupiah: -9_000))
        XCTAssertEqual(voidDay.cashTotal, Money(rupiah: -9_990))
        XCTAssertEqual(voidDay.qrisTotal, .zero)
        XCTAssertEqual(voidDay.voidCount, 1)
        XCTAssertEqual(voidDay.voidedTotal, Money(rupiah: 9_990))
        let reversal = try XCTUnwrap(voidDay.voids.first)
        XCTAssertEqual(reversal.reference, sale.reference, "the original stays traceable")
        XCTAssertEqual(reversal.saleBusinessDate, paidDay)
        XCTAssertEqual(reversal.method, .cash)
        XCTAssertEqual(reversal.reason, "Pembeli batal")
        await store.close()
    }

    func testVoidOnTheSameDayNetsTheDayToZero() async throws {
        let (_, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, method: .cash)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: sale.id, operationKey: UUID(), reason: "Salah input")
        )

        let day = try await store.salesDay(sale.businessDate)
        XCTAssertEqual(day.saleCount, 1)
        XCTAssertEqual(day.voidCount, 1)
        XCTAssertEqual(day.netSales, .zero, "sale counted, reversal posted on the same day")
        XCTAssertEqual(day.cashTotal, .zero)
        await store.close()
    }

    func testDayRolloverKeepsEachDaySeparate() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, method: .cash)
        let todayKey = sale.businessDate

        // Fixture: move the recorded sale to the previous day, the way a sale
        // from yesterday would sit in the database today.
        let yesterday = dayKey(Date().addingTimeInterval(-86_400))
        let connection = try database.rawConnection()
        defer { connection.close() }
        let move = try connection.prepare(
            "UPDATE sale SET business_date = ? WHERE id = ?"
        )
        try move.bindText(yesterday, at: 1)
        try move.bindText(sale.id.uuidString, at: 2)
        try move.run()
        XCTAssertEqual(move.changes, 1)

        let yesterdayDay = try await store.salesDay(yesterday)
        XCTAssertEqual(yesterdayDay.saleCount, 1)
        XCTAssertEqual(yesterdayDay.netSales, Money(rupiah: 9_000))

        let today = try await store.todaysSalesDay()
        XCTAssertEqual(today.businessDate, todayKey)
        XCTAssertEqual(today.isQuiet, true, "yesterday's sale is not counted today")
        await store.close()
    }

    func testDayReadsWriteNothing() async throws {
        let (database, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        let sale = try await sell(store, product: product, method: .qris)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: sale.id, operationKey: UUID(), reason: "Batal")
        )

        let connection = try database.rawConnection()
        defer { connection.close() }
        func counts() throws -> [Int64] {
            [
                try connection.scalarInt("SELECT count(*) FROM sale"),
                try connection.scalarInt("SELECT count(*) FROM payment"),
                try connection.scalarInt("SELECT count(*) FROM sale_void"),
                try connection.scalarInt("SELECT count(*) FROM stock_movement")
            ]
        }
        let before = try counts()
        _ = try await store.salesDay(sale.businessDate)
        _ = try await store.todaysSalesDay()
        XCTAssertEqual(try counts(), before, "reporting is read-only")
        await store.close()
    }
}
