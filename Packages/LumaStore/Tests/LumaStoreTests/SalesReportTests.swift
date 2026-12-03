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


    // MARK: - Story 4.1: period window, totals, search (D20/D21)

    /// A wall-clock moment in the shop's zone, so the period rules are tested
    /// around a Sunday, a month end and the new year instead of "now".
    private func moment(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 10,
        timeZoneIdentifier: String = "Asia/Jakarta"
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        return calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour)
        ) ?? Date()
    }

    /// Moves a business-date key by whole days in the shop's zone.
    private func shifted(
        _ key: String,
        by days: Int,
        timeZoneIdentifier: String = "Asia/Jakarta"
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: key) else { return key }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        guard let moved = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        return formatter.string(from: moved)
    }

    private func moveSale(
        _ database: TestDatabase,
        saleID: UUID,
        to businessDate: String
    ) throws {
        let connection = try database.rawConnection()
        defer { connection.close() }
        let statement = try connection.prepare(
            "UPDATE sale SET business_date = ? WHERE id = ?"
        )
        try statement.bindText(businessDate, at: 1)
        try statement.bindText(saleID.uuidString, at: 2)
        try statement.run()
        XCTAssertEqual(statement.changes, 1)
    }

    private func addProduct(
        _ store: LumaStore,
        name: String,
        price: Int64
    ) async throws -> Product {
        try await store.createProduct(
            ProductDraft(
                name: name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price,
                openingQuantity: Quantity(thousandths: 100_000)
            )
        )
    }

    func testPeriodCopyMatchesTheDesignBrief() {
        XCTAssertEqual(
            SalesPeriod.allCases.map(\.displayName),
            ["Hari ini", "Minggu ini", "Bulan ini", "Semua waktu"]
        )
        XCTAssertEqual(SalesPeriod.today.cardTitle, "Penjualan hari ini")
        XCTAssertEqual(SalesPeriod.week.cardTitle, "Penjualan minggu ini")
        XCTAssertEqual(SalesPeriod.month.cardTitle, "Penjualan bulan ini")
        XCTAssertEqual(SalesPeriod.all.cardTitle, "Semua penjualan")
    }

    func testPeriodWindowStartsWeeksOnMondayAndUsesTheShopZone() async throws {
        let (_, store, _) = try await makeStore()

        let wednesday = moment(2026, 12, 2)
        let today = try await store.salesPeriodRange(.today, now: wednesday)
        XCTAssertEqual(today.startDate, "2026-12-02")
        XCTAssertEqual(today.endDate, "2026-12-02")

        let week = try await store.salesPeriodRange(.week, now: wednesday)
        XCTAssertEqual(week.startDate, "2026-11-30", "a Monday")
        XCTAssertEqual(week.endDate, "2026-12-06", "a Sunday")

        let month = try await store.salesPeriodRange(.month, now: wednesday)
        XCTAssertEqual(month.startDate, "2026-12-01")
        XCTAssertEqual(month.endDate, "2026-12-31")

        // Sunday still belongs to the week that opened on Monday.
        let sunday = try await store.salesPeriodRange(.week, now: moment(2026, 12, 6))
        XCTAssertEqual(sunday.startDate, "2026-11-30")
        XCTAssertEqual(sunday.endDate, "2026-12-06")

        // A Friday new year belongs to the week that began in December.
        let newYearWeek = try await store.salesPeriodRange(.week, now: moment(2027, 1, 1))
        XCTAssertEqual(newYearWeek.startDate, "2026-12-28")
        XCTAssertEqual(newYearWeek.endDate, "2027-01-03")
        let newYearMonth = try await store.salesPeriodRange(.month, now: moment(2027, 1, 1))
        XCTAssertEqual(newYearMonth.startDate, "2027-01-01")
        XCTAssertEqual(newYearMonth.endDate, "2027-01-31")

        // 17:30 UTC is already the next day in Jakarta.
        let evening = Date(timeIntervalSince1970: 1_796_146_200) // 2026-12-01T17:30Z
        let jakarta = try await store.salesPeriodRange(.today, now: evening)
        XCTAssertEqual(jakarta.startDate, "2026-12-02")

        await store.close()
    }

    func testPeriodWindowUsesEachShopsOwnZone() async throws {
        let (_, jakarta, _) = try await makeStore()
        let (_, honolulu, _) = try await makeStore(timeZoneIdentifier: "Pacific/Honolulu")
        let evening = Date(timeIntervalSince1970: 1_796_146_200) // 2026-12-01T17:30Z

        let jakartaToday = try await jakarta.salesPeriodRange(.today, now: evening)
        let honoluluToday = try await honolulu.salesPeriodRange(.today, now: evening)
        XCTAssertEqual(jakartaToday.startDate, "2026-12-02")
        XCTAssertEqual(honoluluToday.startDate, "2026-12-01")

        await jakarta.close()
        await honolulu.close()
    }

    func testEmptyStoreHasATodayWindowForEveryPeriod() async throws {
        let (_, store, _) = try await makeStore()
        let now = moment(2026, 12, 2)

        for period in SalesPeriod.allCases {
            let range = try await store.salesPeriodRange(period, now: now)
            let summary = try await store.salesSummary(range)
            XCTAssertEqual(summary.recordedCount, 0, "\(period)")
            XCTAssertEqual(summary.voidCount, 0, "\(period)")
            XCTAssertTrue(summary.isQuiet, "\(period)")
            let activity = try await store.salesActivity(range)
            XCTAssertTrue(activity.isEmpty, "\(period)")
        }
        let all = try await store.salesPeriodRange(.all, now: now)
        XCTAssertEqual(all.startDate, "2026-12-02")
        XCTAssertEqual(all.endDate, "2026-12-02")

        await store.close()
    }

    func testTodaySummaryEqualsTheBerandaDay() async throws {
        let (_, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        let cash = try await sell(store, product: product, method: .cash)
        _ = try await sell(store, product: product, method: .qris)

        let range = try await store.salesPeriodRange(.today)
        let summary = try await store.salesSummary(range)
        let day = try await store.salesDay(cash.businessDate)

        XCTAssertEqual(summary.netSales, day.netSales)
        XCTAssertEqual(summary.cashTotal, day.cashTotal)
        XCTAssertEqual(summary.qrisTotal, day.qrisTotal)
        XCTAssertEqual(summary.recordedCount, day.saleCount)
        XCTAssertEqual(summary.cardDay, day, "D20's Hari ini card is D04's card")
        XCTAssertEqual(summary.netSales, Money(rupiah: 18_000))
        XCTAssertEqual(summary.cashTotal, Money(rupiah: 9_990))
        XCTAssertEqual(summary.qrisTotal, Money(rupiah: 9_990))
        XCTAssertGreaterThan(summary.recordedTotal, summary.netSales)

        await store.close()
    }

    func testWeekWindowCountsOnlyItsDays() async throws {
        let (database, store, product) = try await makeStore()
        let insideFirst = try await sell(store, product: product)
        let insideLast = try await sell(store, product: product)
        let outside = try await sell(store, product: product)

        let week = try await store.salesPeriodRange(.week)
        try moveSale(database, saleID: insideFirst.id, to: week.startDate)
        try moveSale(database, saleID: insideLast.id, to: week.endDate)
        try moveSale(database, saleID: outside.id, to: shifted(week.startDate, by: -1))

        let weekSummary = try await store.salesSummary(week)
        XCTAssertEqual(weekSummary.recordedCount, 2)
        XCTAssertEqual(weekSummary.netSales, Money(rupiah: 18_000))

        let outsideSummary = try await store.salesSummary(
            SalesPeriodRange(
                period: .week,
                startDate: shifted(week.startDate, by: -1),
                endDate: shifted(week.startDate, by: -1)
            )
        )
        XCTAssertEqual(outsideSummary.recordedCount, 1)

        let all = try await store.salesSummary(try await store.salesPeriodRange(.all))
        XCTAssertEqual(all.recordedCount, 3)

        await store.close()
    }

    func testAllTimeStartsAtTheOldestRecordedDate() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product)
        let oldKey = shifted(sale.businessDate, by: -40)
        try moveSale(database, saleID: sale.id, to: oldKey)

        let all = try await store.salesPeriodRange(.all)
        XCTAssertEqual(all.startDate, oldKey)
        XCTAssertEqual(all.endDate, sale.businessDate)

        await store.close()
    }

    func testVoidPostedInTheWindowReversesOnlyThatWindow() async throws {
        let (_, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        let cancelled = try await sell(store, product: product, method: .cash)
        let kept = try await sell(store, product: product, method: .cash)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: cancelled.id, operationKey: UUID(), reason: "Salah input")
        )

        let day = try await store.salesDay(kept.businessDate)
        XCTAssertEqual(day.saleCount, 2)
        XCTAssertEqual(day.netSales, Money(rupiah: 9_000), "both sales minus the reversal")
        XCTAssertEqual(day.cashTotal, Money(rupiah: 9_990))
        XCTAssertEqual(day.voidCount, 1)

        // The same numbers through the window API, including "Hari ini".
        let range = try await store.salesPeriodRange(.today)
        let summary = try await store.salesSummary(range)
        XCTAssertEqual(summary.netSales, day.netSales)
        XCTAssertEqual(summary.cashTotal, day.cashTotal)
        XCTAssertEqual(summary.recordedCount, 2)
        XCTAssertEqual(summary.voidCount, 1)
        XCTAssertEqual(summary.cardDay, day)

        await store.close()
    }

    func testVoidPostedTomorrowDoesNotTouchTodayWindow() async throws {
        let (_, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        let sale = try await sell(store, product: product, method: .cash)
        let tomorrow = Date().addingTimeInterval(86_400)
        _ = try await store.voidSale(
            VoidSaleRequest(
                saleID: sale.id,
                operationKey: UUID(),
                reason: "Pembeli batal",
                voidedAt: tomorrow
            )
        )

        let today = try await store.salesPeriodRange(.today)
        let todaySummary = try await store.salesSummary(today)
        XCTAssertEqual(todaySummary.recordedCount, 1, "the paid day stays as recorded")
        XCTAssertEqual(todaySummary.netSales, Money(rupiah: 9_000))
        XCTAssertEqual(todaySummary.cashTotal, Money(rupiah: 9_990))
        XCTAssertEqual(todaySummary.voidCount, 0)

        let tomorrowKey = dayKey(tomorrow)
        let tomorrowSummary = try await store.salesSummary(
            SalesPeriodRange(period: .today, startDate: tomorrowKey, endDate: tomorrowKey)
        )
        XCTAssertEqual(tomorrowSummary.recordedCount, 0)
        XCTAssertEqual(tomorrowSummary.netSales, Money(rupiah: -9_000))
        XCTAssertEqual(tomorrowSummary.cashTotal, Money(rupiah: -9_990))
        XCTAssertEqual(tomorrowSummary.voidCount, 1)

        await store.close()
    }

    func testVoidOnlyWindowShowsTheReversalWithoutRecordedSales() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, method: .cash)
        let today = sale.businessDate
        let yesterday = shifted(today, by: -1)
        try moveSale(database, saleID: sale.id, to: yesterday)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: sale.id, operationKey: UUID(), reason: "Salah input")
        )

        let range = SalesPeriodRange(period: .today, startDate: today, endDate: today)
        let summary = try await store.salesSummary(range)
        XCTAssertEqual(summary.recordedCount, 0)
        XCTAssertTrue(summary.isVoidOnly)
        XCTAssertEqual(summary.voidCount, 1)
        XCTAssertEqual(summary.netSales, Money(rupiah: -9_000))
        XCTAssertEqual(summary.cashTotal, Money(rupiah: -9_000))

        let activity = try await store.salesActivity(range)
        XCTAssertEqual(activity.count, 1)
        XCTAssertEqual(activity[0].businessDate, today)
        XCTAssertTrue(activity[0].sales.isEmpty)
        XCTAssertEqual(activity[0].voids.count, 1)
        XCTAssertEqual(activity[0].voids[0].reference, sale.reference)
        XCTAssertEqual(activity[0].voids[0].saleBusinessDate, yesterday)

        let paidOnly = SalesPeriodRange(period: .today, startDate: yesterday, endDate: yesterday)
        let paidActivity = try await store.salesActivity(paidOnly)
        XCTAssertEqual(paidActivity.count, 1)
        XCTAssertEqual(paidActivity[0].sales.count, 1)
        XCTAssertTrue(paidActivity[0].voids.isEmpty)

        await store.close()
    }

    /// "Hari ini" is a window like the others: when the only event today is a
    /// cancellation, D20 must show the same void-only state it shows for a week
    /// or a month, without inventing a sale.
    func testTodayIsVoidOnlyWhenTheOnlyEventIsACancellation() async throws {
        let (database, store, product) = try await makeStore()
        let sale = try await sell(store, product: product, method: .cash)
        let today = sale.businessDate
        let yesterday = shifted(today, by: -1)
        try moveSale(database, saleID: sale.id, to: yesterday)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: sale.id, operationKey: UUID(), reason: "Salah input")
        )

        let day = try await store.salesDay(today)
        let range = try await store.salesPeriodRange(.today)
        let summary = try await store.salesSummary(range)

        XCTAssertEqual(day.saleCount, 0)
        XCTAssertTrue(day.isVoidOnly, "D20's Hari ini shows the void-only notice")
        XCTAssertTrue(summary.isVoidOnly)
        XCTAssertEqual(day.isVoidOnly, summary.isVoidOnly, "one rule for a day and a window")
        XCTAssertEqual(summary.recordedCount, 0, "no recorded sale is invented")
        XCTAssertEqual(day.netSales, Money(rupiah: -9_000))
        XCTAssertEqual(day.cashTotal, Money(rupiah: -9_000))

        // A quiet day is neither void-only nor a sale.
        let quiet = try await store.salesDay(shifted(today, by: -30))
        XCTAssertFalse(quiet.isVoidOnly)
        XCTAssertTrue(quiet.isQuiet)

        await store.close()
    }

    func testSearchFiltersRowsWithoutChangingTotals() async throws {
        let (_, store, coffee) = try await makeStore(price: 9_000)
        let sugar = try await addProduct(store, name: "Gula Pasir", price: 10_000)
        let coffeeSale = try await sell(store, product: coffee)
        let sugarSale = try await sell(store, product: sugar)

        let range = try await store.salesPeriodRange(.today)
        let before = try await store.salesSummary(range)
        XCTAssertEqual(before.recordedCount, 2)
        XCTAssertEqual(before.netSales, Money(rupiah: 19_000))

        let byReference = try await store.salesActivity(range, matching: sugarSale.reference)
        XCTAssertEqual(byReference.flatMap(\.sales).count, 1)
        XCTAssertEqual(byReference.flatMap(\.sales).first?.id, sugarSale.id)

        let byCoffee = try await store.salesActivity(range, matching: "kopi")
        XCTAssertEqual(byCoffee.flatMap(\.sales).count, 1, "search is case-insensitive")
        XCTAssertEqual(byCoffee.flatMap(\.sales).first?.id, coffeeSale.id)

        let partial = try await store.salesActivity(range, matching: "LR-")
        XCTAssertEqual(partial.flatMap(\.sales).count, 2)

        let missing = try await store.salesActivity(range, matching: "teh celup")
        XCTAssertTrue(missing.isEmpty)
        let after = try await store.salesSummary(range)
        XCTAssertEqual(after, before, "search never changes totals")

        await store.close()
    }

    func testSearchKeepsTheHistoricalProductNameAndArchivedSale() async throws {
        let (database, store, product) = try await makeStore(price: 9_000)
        let sale = try await sell(store, product: product)
        let range = try await store.salesPeriodRange(.today)

        // Rename and archive after the sale: the receipt and D20 must still
        // answer to the name captured on the sale line.
        let connection = try database.rawConnection()
        defer { connection.close() }
        let rename = try connection.prepare(
            "UPDATE product SET name = ? WHERE id = ?"
        )
        try rename.bindText("Kopi Lama", at: 1)
        try rename.bindText(product.id.uuidString, at: 2)
        try rename.run()
        XCTAssertEqual(rename.changes, 1)
        try await store.archiveProduct(id: product.id)

        let historic = try await store.salesActivity(range, matching: "Kopi Bubuk")
        XCTAssertEqual(historic.flatMap(\.sales).count, 1)
        XCTAssertEqual(historic.flatMap(\.sales).first?.reference, sale.reference)

        let newName = try await store.salesActivity(range, matching: "Kopi Lama")
        XCTAssertTrue(newName.isEmpty, "history keeps the name it was sold under")

        await store.close()
    }

    func testSearchAlsoFindsTheVoidOfAMatchingSale() async throws {
        let (_, store, product) = try await makeStore()
        let sale = try await sell(store, product: product)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: sale.id, operationKey: UUID(), reason: "Salah input")
        )
        let range = try await store.salesPeriodRange(.today)

        let activity = try await store.salesActivity(range, matching: "Kopi")
        XCTAssertEqual(activity.count, 1)
        XCTAssertEqual(activity[0].sales.count, 1)
        XCTAssertEqual(activity[0].voids.count, 1)
        XCTAssertEqual(activity[0].voids[0].reference, sale.reference)

        let summary = try await store.salesSummary(range)
        XCTAssertEqual(summary.recordedCount, 1, "the cancelled sale is still a recorded one")
        XCTAssertEqual(summary.voidCount, 1)
        XCTAssertEqual(summary.netSales, .zero)

        await store.close()
    }

    func testActivityGroupsByBusinessDateNewestFirst() async throws {
        let (database, store, product) = try await makeStore()
        let todaySale = try await sell(store, product: product)
        let oldSale = try await sell(store, product: product)
        let threeDaysAgo = shifted(todaySale.businessDate, by: -3)
        try moveSale(database, saleID: oldSale.id, to: threeDaysAgo)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: todaySale.id, operationKey: UUID(), reason: "Salah input")
        )

        let range = SalesPeriodRange(
            period: .week,
            startDate: threeDaysAgo,
            endDate: todaySale.businessDate
        )
        let activity = try await store.salesActivity(range)
        XCTAssertEqual(activity.map(\.businessDate), [todaySale.businessDate, threeDaysAgo])
        XCTAssertEqual(activity[0].sales.count, 1)
        XCTAssertEqual(activity[0].voids.count, 1)
        XCTAssertEqual(activity[1].sales.count, 1)
        XCTAssertTrue(activity[1].voids.isEmpty)

        await store.close()
    }

    func testInvalidDatesAndReversedWindowsAreRejected() async throws {
        let (_, store, _) = try await makeStore()

        for bad in ["2026-13-45", "2026-02-30", "2026-1-01", "20261201", "2026-12-32", ""] {
            do {
                _ = try await store.salesDay(bad)
                XCTFail("accepted \(bad)")
            } catch let error as StoreError {
                guard case .invalidValue = error else {
                    XCTFail("wrong error for \(bad): \(error)")
                    continue
                }
            }
        }

        let reversed = SalesPeriodRange(
            period: .week,
            startDate: "2026-12-05",
            endDate: "2026-12-01"
        )
        do {
            _ = try await store.salesSummary(reversed)
            XCTFail("accepted a reversed window")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                XCTFail("wrong error: \(error)")
                return
            }
        }
        do {
            _ = try await store.salesActivity(reversed)
            XCTFail("accepted a reversed window")
        } catch let error as StoreError {
            guard case .invalidValue = error else {
                XCTFail("wrong error: \(error)")
                return
            }
        }

        await store.close()
    }

    func testPeriodReadsWriteNothingAndLeaveTodaysDayAlone() async throws {
        let (database, store, product) = try await makeStore(ppnRateBasisPoints: 1_100)
        let sale = try await sell(store, product: product, method: .qris)
        _ = try await store.voidSale(
            VoidSaleRequest(saleID: sale.id, operationKey: UUID(), reason: "Batal")
        )

        let before = try await store.todaysSalesDay()
        let connection = try database.rawConnection()
        defer { connection.close() }
        func counts() throws -> [Int64] {
            [
                try connection.scalarInt("SELECT count(*) FROM sale"),
                try connection.scalarInt("SELECT count(*) FROM payment"),
                try connection.scalarInt("SELECT count(*) FROM sale_void"),
                try connection.scalarInt("SELECT count(*) FROM sale_line"),
                try connection.scalarInt("SELECT count(*) FROM stock_movement"),
                try connection.scalarInt("SELECT user_version FROM pragma_user_version")
            ]
        }
        let snapshot = try counts()

        for period in SalesPeriod.allCases {
            let range = try await store.salesPeriodRange(period)
            _ = try await store.salesSummary(range)
            _ = try await store.salesActivity(range, matching: "Kopi")
            _ = try await store.salesActivity(range)
        }
        _ = try await store.todaysSalesDay()

        XCTAssertEqual(try counts(), snapshot, "reporting stays read-only")
        let after = try await store.todaysSalesDay()
        XCTAssertEqual(after, before, "D04's day is untouched")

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

    func testDashboardFixtureTotalsAndTaxGapMatchBetweenPPNOnAndOff() async throws {
        func runFixture(ppnEnabled: Bool) async throws -> (SalesDay, SalesPeriodSummary, [ProductSummary]) {
            let db = try makeTestDatabase()
            let store = try db.open()
            try await store.saveShop(
                try Shop(
                    name: "Luma",
                    timeZoneIdentifier: "Asia/Jakarta",
                    ppnEnabled: ppnEnabled,
                    ppnRateBasisPoints: ppnEnabled ? 1_100 : 0
                )
            )
            let coffee = try await store.createProduct(
                ProductDraft(
                    name: "Kopi Bubuk",
                    baseUnitLabel: "bungkus",
                    sellingPriceRupiah: 2_000,
                    openingQuantity: Quantity(thousandths: 100_000),
                    openingCostRupiah: 1_000
                )
            )
            let sugar = try await store.createProduct(
                ProductDraft(
                    name: "Gula Pasir",
                    baseUnitLabel: "kg",
                    baseIncrement: Quantity(thousandths: 500),
                    sellingPriceRupiah: 10_000,
                    openingQuantity: Quantity(thousandths: 5_000),
                    openingCostRupiah: 5_000
                )
            )
            let eggs = try await store.createProduct(
                ProductDraft(
                    name: "Telur Ayam",
                    baseUnitLabel: "kg",
                    sellingPriceRupiah: 28_000,
                    openingQuantity: Quantity(thousandths: 1_000),
                    openingCostRupiah: 22_000
                )
            )
            let oil = try await store.createProduct(
                ProductDraft(
                    name: "Minyak Goreng 1L",
                    baseUnitLabel: "botol",
                    sellingPriceRupiah: 18_500,
                    openingQuantity: Quantity(thousandths: 1_000),
                    openingCostRupiah: 15_000
                )
            )

            _ = try await store.addToCart(productID: sugar.id, quantityThousandths: 1_000)
            _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 2_000)
            _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

            _ = try await store.addToCart(productID: eggs.id, quantityThousandths: 3_000)
            _ = try await store.addToCart(productID: oil.id, quantityThousandths: 2_000)
            _ = try await store.checkout(
                CheckoutRequest(checkoutID: UUID(), method: .qris, confirmedAt: Date())
            )

            let homeDay = try await store.todaysSalesDay()
            let salesRange = try await store.salesPeriodRange(.today)
            let salesPeriodSummary = try await store.salesSummary(salesRange)
            let negative = try await store.listProducts(ProductQuery(search: "", filter: .active))
                .filter { $0.balance.isNegative }
            await store.close()
            _ = db
            return (homeDay, salesPeriodSummary, negative)
        }

        let (onDay, onPeriod, onNegative) = try await runFixture(ppnEnabled: true)
        XCTAssertEqual(onDay.netSales, Money(rupiah: 135_000))
        XCTAssertEqual(onDay.cashTotal, Money(rupiah: 15_540))
        XCTAssertEqual(onDay.qrisTotal, Money(rupiah: 134_310))
        XCTAssertEqual(onDay.recordedTotal, Money(rupiah: 149_850))
        XCTAssertEqual(onDay.recordedTotal.rupiah - onDay.netSales.rupiah, 14_850)
        XCTAssertEqual(onDay.saleCount, 2)
        XCTAssertEqual(onPeriod.netSales, onDay.netSales)
        XCTAssertEqual(onPeriod.cashTotal, onDay.cashTotal)
        XCTAssertEqual(onPeriod.qrisTotal, onDay.qrisTotal)
        XCTAssertEqual(onPeriod.recordedCount, onDay.saleCount)
        XCTAssertEqual(onNegative.map(\.name), ["Minyak Goreng 1L", "Telur Ayam"])
        XCTAssertEqual(onNegative.map(\.balance.thousandths), [-1_000, -2_000])

        let (offDay, offPeriod, _) = try await runFixture(ppnEnabled: false)
        XCTAssertEqual(offDay.netSales, Money(rupiah: 135_000))
        XCTAssertEqual(offDay.cashTotal, Money(rupiah: 14_000))
        XCTAssertEqual(offDay.qrisTotal, Money(rupiah: 121_000))
        XCTAssertEqual(offDay.recordedTotal, offDay.netSales)
        XCTAssertEqual(offDay.recordedTotal.rupiah - offDay.netSales.rupiah, 0)
        XCTAssertEqual(offDay.saleCount, 2)
        XCTAssertEqual(offPeriod.netSales, offDay.netSales)
        XCTAssertEqual(offPeriod.cashTotal, offDay.cashTotal)
        XCTAssertEqual(offPeriod.qrisTotal, offDay.qrisTotal)
    }

    /// Proves that the `D04-healthy` gallery seed keeps the exact same PPN ON
    /// sales totals and D20 parity while producing zero negative balances so
    /// D04 omits the healthy card (`showsHomeAlertBanner == false`).
    func testDashboardHealthyFixtureKeepsSalesAndHidesHomeStockAlertBanner() async throws {
        let db = try makeTestDatabase()
        let store = try db.open()
        try await store.saveShop(
            try Shop(
                name: "Luma",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: true,
                ppnRateBasisPoints: 1_100
            )
        )
        let coffee = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 2_000,
                openingQuantity: Quantity(thousandths: 100_000),
                openingCostRupiah: 1_000
            )
        )
        let sugar = try await store.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "kg",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 10_000,
                openingQuantity: Quantity(thousandths: 5_000),
                openingCostRupiah: 5_000
            )
        )
        let eggs = try await store.createProduct(
            ProductDraft(
                name: "Telur Ayam",
                baseUnitLabel: "kg",
                sellingPriceRupiah: 28_000,
                openingQuantity: Quantity(thousandths: 10_000),
                openingCostRupiah: 22_000
            )
        )
        let oil = try await store.createProduct(
            ProductDraft(
                name: "Minyak Goreng 1L",
                baseUnitLabel: "botol",
                sellingPriceRupiah: 18_500,
                openingQuantity: Quantity(thousandths: 12_000),
                openingCostRupiah: 15_000
            )
        )

        _ = try await store.addToCart(productID: sugar.id, quantityThousandths: 1_000)
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 2_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

        _ = try await store.addToCart(productID: eggs.id, quantityThousandths: 3_000)
        _ = try await store.addToCart(productID: oil.id, quantityThousandths: 2_000)
        _ = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .qris, confirmedAt: Date())
        )

        let day = try await store.todaysSalesDay()
        XCTAssertEqual(day.netSales, Money(rupiah: 135_000))
        XCTAssertEqual(day.cashTotal, Money(rupiah: 15_540))
        XCTAssertEqual(day.qrisTotal, Money(rupiah: 134_310))
        XCTAssertEqual(day.recordedTotal, Money(rupiah: 149_850))
        XCTAssertEqual(day.recordedTotal.rupiah - day.netSales.rupiah, 14_850)
        XCTAssertEqual(day.saleCount, 2)

        let negative = try await store.productsWithNegativeBalance()
        XCTAssertTrue(negative.isEmpty)

        var board = StockAlertBoard()
        let ticket = board.beginRead()
        XCTAssertTrue(board.finishRead(ticket, with: negative))
        XCTAssertTrue(board.isHealthy)
        XCTAssertFalse(board.showsHomeAlertBanner)

        await store.close()
        _ = db
    }
}
