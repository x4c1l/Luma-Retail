import XCTest
import LumaDomain
@testable import LumaStore

/// D20 state: what is on screen must belong to the period and query it answers.
///
/// These are the slow, failed and rapid-switch cases QA reported (L1). They run
/// on Linux because the board is a plain value type: a read is started with a
/// ticket, and the test feeds results in any order it likes.
final class SalesPeriodBoardTests: XCTestCase {
    // MARK: - Fixtures

    private func range(
        _ period: SalesPeriod,
        _ start: String,
        _ end: String
    ) -> SalesPeriodRange {
        SalesPeriodRange(period: period, startDate: start, endDate: end)
    }

    private func summary(
        _ period: SalesPeriod,
        start: String,
        end: String,
        net: Int64 = 9_000,
        count: Int = 1,
        voids: [VoidedSale] = []
    ) -> SalesPeriodSummary {
        SalesPeriodSummary(
            range: range(period, start, end),
            netSales: Money(rupiah: net),
            cashTotal: Money(rupiah: net),
            qrisTotal: .zero,
            recordedCount: count,
            voids: voids
        )
    }

    private func voided(_ date: String) -> VoidedSale {
        VoidedSale(
            id: UUID(),
            saleID: UUID(),
            reference: "LR-\(date.replacingOccurrences(of: "-", with: ""))-0001",
            saleBusinessDate: date,
            method: .cash,
            netAmount: Money(rupiah: 9_000),
            total: Money(rupiah: 9_000),
            reason: "Salah input",
            voidedAt: Date(timeIntervalSince1970: 1_796_146_200)
        )
    }

    private func activityDay(_ date: String) -> SalesActivityDay {
        SalesActivityDay(businessDate: date, sales: [], voids: [voided(date)])
    }

    /// Drives one successful read the way the model does: begin, then finish.
    @discardableResult
    private func publish(
        _ board: inout SalesPeriodBoard,
        summary newSummary: SalesPeriodSummary,
        rows: [SalesActivityDay]
    ) -> Bool {
        let summaryTicket = board.beginSummaryRead()
        let activityTicket = board.beginActivityRead()
        let tookSummary = board.finishSummaryRead(summaryTicket, with: newSummary)
        board.finishActivityRead(activityTicket, with: rows)
        return tookSummary
    }

    // MARK: - L1: period changes

    func testSwitchingPeriodDropsTheFiguresBeforeTheNewReadArrives() {
        var board = SalesPeriodBoard()
        board.select(period: .week)
        publish(
            &board,
            summary: summary(.week, start: "2026-11-30", end: "2026-12-06", net: 90_000),
            rows: [activityDay("2026-12-01")]
        )
        XCTAssertEqual(board.summary?.netSales, Money(rupiah: 90_000))
        XCTAssertFalse(board.activity.isEmpty)

        XCTAssertTrue(board.select(period: .month))

        XCTAssertNil(board.summary, "the week's money cannot sit under the month title")
        XCTAssertTrue(board.activity.isEmpty, "the week's rows cannot sit under the month title")
        XCTAssertNil(board.summaryError, "changing period is not an error")
        XCTAssertTrue(board.isLoadingSummary)
        XCTAssertTrue(board.isLoadingActivity)
        XCTAssertEqual(board.period, .month)
    }

    func testSlowReadForThePreviousPeriodIsDroppedAfterASwitch() {
        var board = SalesPeriodBoard()
        board.select(period: .week)
        let slowSummary = board.beginSummaryRead()
        let slowRows = board.beginActivityRead()

        board.select(period: .month)

        XCTAssertFalse(
            board.finishSummaryRead(
                slowSummary,
                with: summary(.week, start: "2026-11-30", end: "2026-12-06")
            ),
            "a read for the old period must not publish"
        )
        XCTAssertFalse(
            board.finishActivityRead(slowRows, with: [activityDay("2026-12-01")]),
            "a read for the old period must not fill the list"
        )
        XCTAssertNil(board.summary)
        XCTAssertTrue(board.activity.isEmpty)
        XCTAssertTrue(board.isLoadingSummary, "the newer read is still running")

        let current = board.beginSummaryRead()
        XCTAssertTrue(
            board.finishSummaryRead(
                current,
                with: summary(.month, start: "2026-12-01", end: "2026-12-31", net: 120_000)
            )
        )
        XCTAssertEqual(board.summary?.range.period, .month)
        XCTAssertEqual(board.summary?.netSales, Money(rupiah: 120_000))
    }

    func testFailedReadShowsTheErrorWithoutThePreviousPeriodsMoney() {
        var board = SalesPeriodBoard()
        board.select(period: .week)
        publish(
            &board,
            summary: summary(.week, start: "2026-11-30", end: "2026-12-06", net: 90_000),
            rows: [activityDay("2026-12-01")]
        )

        board.select(period: .month)
        let ticket = board.beginSummaryRead()
        XCTAssertTrue(board.failSummaryRead(ticket, message: "Ringkasan periode gagal dimuat."))

        XCTAssertNil(board.summary, "no figures next to the error")
        XCTAssertEqual(board.summaryError, "Ringkasan periode gagal dimuat.")
        XCTAssertFalse(board.isLoadingSummary)
        XCTAssertEqual(board.period, .month)
    }

    func testRapidSwitchKeepsOnlyTheNewestPeriodsFigures() {
        var board = SalesPeriodBoard()

        board.select(period: .month)
        let firstMonth = board.beginSummaryRead()
        board.select(period: .week)
        let week = board.beginSummaryRead()
        board.select(period: .month)
        let lastMonth = board.beginSummaryRead()

        XCTAssertFalse(
            board.finishSummaryRead(
                firstMonth,
                with: summary(.month, start: "2026-12-01", end: "2026-12-31", net: 1_000)
            ),
            "the first month read is older than the one on screen"
        )
        XCTAssertFalse(
            board.finishSummaryRead(
                week,
                with: summary(.week, start: "2026-11-30", end: "2026-12-06", net: 2_000)
            ),
            "the week is no longer the shown period"
        )
        XCTAssertNil(board.summary)

        XCTAssertTrue(
            board.finishSummaryRead(
                lastMonth,
                with: summary(.month, start: "2026-12-01", end: "2026-12-31", net: 3_000)
            )
        )
        XCTAssertEqual(board.period, .month)
        XCTAssertEqual(board.summary?.netSales, Money(rupiah: 3_000))
        XCTAssertEqual(board.summary?.range.period, board.period)
    }

    func testActivityForAnotherPeriodCannotPublish() {
        var board = SalesPeriodBoard()
        board.select(period: .week)
        let weekRows = board.beginActivityRead()
        board.select(period: .month)

        XCTAssertFalse(board.finishActivityRead(weekRows, with: [activityDay("2026-12-01")]))
        XCTAssertTrue(board.activity.isEmpty)

        let monthRows = board.beginActivityRead()
        XCTAssertTrue(board.finishActivityRead(monthRows, with: [activityDay("2026-12-02")]))
        XCTAssertEqual(board.activity.map(\.businessDate), ["2026-12-02"])
    }

    func testRetryPublishesForTheActivePeriodAfterAFailure() {
        var board = SalesPeriodBoard()
        board.select(period: .month)
        let failed = board.beginSummaryRead()
        board.failSummaryRead(failed, message: "Ringkasan periode gagal dimuat.")
        XCTAssertNil(board.summary)

        // The retry is the same read for the period still on screen.
        let retry = board.beginSummaryRead()
        XCTAssertEqual(retry.period, .month)
        XCTAssertTrue(
            board.finishSummaryRead(
                retry,
                with: summary(.month, start: "2026-12-01", end: "2026-12-31", net: 120_000)
            )
        )
        XCTAssertNil(board.summaryError)
        XCTAssertEqual(board.summary?.netSales, Money(rupiah: 120_000))
    }

    // MARK: - L1: search keeps the totals

    func testTypingAQueryClearsTheRowsAndKeepsThePeriodTotals() {
        var board = SalesPeriodBoard()
        board.select(period: .month)
        publish(
            &board,
            summary: summary(.month, start: "2026-12-01", end: "2026-12-31", net: 120_000),
            rows: [activityDay("2026-12-02"), activityDay("2026-12-01")]
        )
        let totals = board.summary
        XCTAssertEqual(board.activity.count, 2)

        XCTAssertTrue(board.search("kopi"))

        XCTAssertEqual(board.summary, totals, "a search never changes a valid period total")
        XCTAssertTrue(board.activity.isEmpty, "rows for the old query are gone")
        XCTAssertNil(board.activityError)
        XCTAssertTrue(board.isLoadingActivity)
        XCTAssertTrue(board.needsActivityRead)

        let ticket = board.beginActivityRead()
        XCTAssertEqual(ticket.query, "kopi")
        XCTAssertTrue(board.finishActivityRead(ticket, with: [activityDay("2026-12-02")]))
        XCTAssertEqual(board.summary, totals)
        XCTAssertEqual(board.activity.map(\.businessDate), ["2026-12-02"])
    }

    func testSlowSearchCannotPublishAfterANewerQuery() {
        var board = SalesPeriodBoard()
        board.select(period: .month)
        publish(
            &board,
            summary: summary(.month, start: "2026-12-01", end: "2026-12-31"),
            rows: [activityDay("2026-12-02")]
        )
        let totals = board.summary

        board.search("kopi")
        let slowKopi = board.beginActivityRead()
        board.search("teh")
        let teh = board.beginActivityRead()

        XCTAssertFalse(
            board.finishActivityRead(slowKopi, with: [activityDay("2026-12-01")]),
            "the field no longer asks for kopi"
        )
        XCTAssertTrue(board.activity.isEmpty)
        XCTAssertNil(board.activityError)

        XCTAssertTrue(board.finishActivityRead(teh, with: [activityDay("2026-12-03")]))
        XCTAssertEqual(board.activity.map(\.businessDate), ["2026-12-03"])
        XCTAssertEqual(board.summary, totals)
    }

    func testFailedSearchKeepsTheValidPeriodTotal() {
        var board = SalesPeriodBoard()
        board.select(period: .month)
        publish(
            &board,
            summary: summary(.month, start: "2026-12-01", end: "2026-12-31", net: 120_000),
            rows: [activityDay("2026-12-02")]
        )
        let totals = board.summary

        board.search("kopi")
        let ticket = board.beginActivityRead()
        XCTAssertTrue(board.failActivityRead(ticket, message: "Daftar penjualan gagal dimuat."))

        XCTAssertEqual(board.summary, totals, "a failed search leaves the total alone")
        XCTAssertEqual(board.activityError, "Daftar penjualan gagal dimuat.")
        XCTAssertTrue(board.activity.isEmpty)
        XCTAssertFalse(board.isLoadingActivity)
    }

    func testAnAppliedQueryDoesNotReadTwice() {
        var board = SalesPeriodBoard()
        XCTAssertTrue(board.needsActivityRead, "the first read still has to happen")

        board.search("kopi")
        XCTAssertTrue(board.needsActivityRead)
        let ticket = board.beginActivityRead()
        XCTAssertFalse(board.needsActivityRead)
        board.finishActivityRead(ticket, with: [])

        XCTAssertFalse(board.search("kopi"), "the same text is not a new intent")
        XCTAssertFalse(board.needsActivityRead)

        XCTAssertTrue(board.search("teh"))
        XCTAssertTrue(board.needsActivityRead)
    }

    // MARK: - L2: void-only uses one rule

    func testVoidOnlyUsesOneRuleForADayAndAWindow() {
        let reversal = voided("2026-12-01")
        let voidOnlyDay = SalesDay(
            businessDate: "2026-12-02",
            netSales: Money(rupiah: -9_000),
            cashTotal: Money(rupiah: -9_000),
            qrisTotal: .zero,
            saleCount: 0,
            voids: [reversal]
        )
        XCTAssertTrue(voidOnlyDay.isVoidOnly)
        XCTAssertFalse(voidOnlyDay.isQuiet)

        let voidOnlyWindow = SalesPeriodSummary(
            range: range(.today, "2026-12-02", "2026-12-02"),
            netSales: Money(rupiah: -9_000),
            cashTotal: Money(rupiah: -9_000),
            qrisTotal: .zero,
            recordedCount: 0,
            voids: [reversal]
        )
        XCTAssertTrue(voidOnlyWindow.isVoidOnly)
        XCTAssertEqual(voidOnlyWindow.cardDay.isVoidOnly, voidOnlyDay.isVoidOnly)

        let quietDay = SalesDay(
            businessDate: "2026-12-02",
            netSales: .zero,
            cashTotal: .zero,
            qrisTotal: .zero,
            saleCount: 0,
            voids: []
        )
        XCTAssertFalse(quietDay.isVoidOnly)
        XCTAssertTrue(quietDay.isQuiet)
    }
}
