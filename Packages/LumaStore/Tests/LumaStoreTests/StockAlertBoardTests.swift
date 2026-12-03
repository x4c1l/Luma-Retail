import XCTest
import LumaDomain
@testable import LumaStore

/// D04/D05 alert state: a failed read is not "Stok terkendali", an empty
/// successful read is, and a slow read cannot overwrite a newer one.
final class StockAlertBoardTests: XCTestCase {
    private func product(name: String, balance: Int64) -> ProductSummary {
        ProductSummary(
            id: UUID(),
            name: name,
            sellingPrice: Money(rupiah: 2_500),
            balance: Quantity(thousandths: balance),
            baseUnitID: UUID(),
            baseUnitLabel: "bungkus",
            baseIncrement: .one,
            isActive: true,
            barcode: nil
        )
    }

    /// Before the first read the board may claim nothing: not healthy, not
    /// failed, so D04 does not flash a healthy card or spurious banner.
    func testAnUnreadBoardClaimsNothing() {
        let board = StockAlertBoard()
        XCTAssertEqual(board.phase, .idle)
        XCTAssertFalse(board.isHealthy)
        XCTAssertFalse(board.showsHomeAlertBanner)
        XCTAssertNil(board.errorMessage)
        XCTAssertEqual(board.alertCount, 0)
    }

    /// A started read drops the previous rows at once, so a refresh that fails
    /// cannot leave an old alert list behind its own error.
    func testAStartedReadClearsTheShownRows() {
        var board = StockAlertBoard()
        let first = board.beginRead()
        XCTAssertTrue(board.finishRead(first, with: [product(name: "Kopi", balance: -2_000)]))
        XCTAssertEqual(board.alertCount, 1)
        XCTAssertTrue(board.showsHomeAlertBanner)

        _ = board.beginRead()
        XCTAssertEqual(board.phase, .loading)
        XCTAssertEqual(board.alertCount, 0)
        XCTAssertFalse(board.isHealthy)
        XCTAssertFalse(board.showsHomeAlertBanner)
    }

    /// Rows mean an active warning, and the count is what D04 shows.
    func testLoadedRowsAreAnActiveWarning() {
        var board = StockAlertBoard()
        let ticket = board.beginRead()
        let rows = [
            product(name: "Gula", balance: -500),
            product(name: "Kopi", balance: -2_000),
        ]
        XCTAssertTrue(board.finishRead(ticket, with: rows))
        XCTAssertEqual(board.phase, .loaded)
        XCTAssertEqual(board.alertCount, 2)
        XCTAssertFalse(board.isHealthy)
        XCTAssertTrue(board.showsHomeAlertBanner)
        XCTAssertNil(board.errorMessage)
    }

    /// An empty successful read is "Stok terkendali" on D05 and stays hidden on D04.
    func testAnEmptySuccessfulReadIsHealthy() {
        var board = StockAlertBoard()
        let ticket = board.beginRead()
        XCTAssertTrue(board.finishRead(ticket, with: []))
        XCTAssertTrue(board.isHealthy)
        XCTAssertFalse(board.showsHomeAlertBanner)
        XCTAssertEqual(board.alertCount, 0)
        XCTAssertNil(board.errorMessage)
    }

    /// A failure clears the rows and carries the message: the screen must not
    /// read "Stok terkendali" when the check itself did not run, and D04 keeps retry visible.
    func testAFailedReadIsNotEmptyAndNotHealthy() {
        var board = StockAlertBoard()
        let first = board.beginRead()
        _ = board.finishRead(first, with: [product(name: "Kopi", balance: -2_000)])

        let second = board.beginRead()
        XCTAssertTrue(
            board.failRead(second, message: "Peringatan stok gagal dimuat. Coba lagi.")
        )
        XCTAssertEqual(board.alertCount, 0)
        XCTAssertFalse(board.isHealthy)
        XCTAssertTrue(board.showsHomeAlertBanner)
        XCTAssertEqual(
            board.errorMessage,
            "Peringatan stok gagal dimuat. Coba lagi."
        )
        XCTAssertEqual(board.phase, .failed("Peringatan stok gagal dimuat. Coba lagi."))
    }

    /// Two reads overlap: the older result arrives last and must be dropped.
    func testTheNewestReadWins() {
        var board = StockAlertBoard()
        let older = board.beginRead()
        let newer = board.beginRead()

        XCTAssertTrue(board.finishRead(newer, with: [product(name: "Gula", balance: -500)]))
        XCTAssertFalse(board.finishRead(older, with: []))
        XCTAssertEqual(board.alertCount, 1)
        XCTAssertTrue(board.showsHomeAlertBanner)
        XCTAssertEqual(board.products.first?.name, "Gula")

        XCTAssertFalse(board.failRead(older, message: "usang"))
        XCTAssertNil(board.errorMessage)
    }

    /// A retry that succeeds takes the error away and shows the new rows, which
    /// is the D04/D05 retry path.
    func testASuccessAfterAFailureClearsTheError() {
        var board = StockAlertBoard()
        let failed = board.beginRead()
        _ = board.failRead(failed, message: "Gagal.")
        XCTAssertTrue(board.showsHomeAlertBanner)

        let retried = board.beginRead()
        XCTAssertTrue(board.finishRead(retried, with: [product(name: "Kopi", balance: -1_000)]))
        XCTAssertNil(board.errorMessage)
        XCTAssertEqual(board.alertCount, 1)
        XCTAssertTrue(board.showsHomeAlertBanner)
    }

    /// A retry that resolves back to zero negative balances clears the error and hides D04's card.
    func testASuccessfulHealthyRetryHidesTheHomeBanner() {
        var board = StockAlertBoard()
        let failed = board.beginRead()
        _ = board.failRead(failed, message: "Gagal.")
        XCTAssertTrue(board.showsHomeAlertBanner)

        let retried = board.beginRead()
        XCTAssertFalse(board.showsHomeAlertBanner)
        XCTAssertTrue(board.finishRead(retried, with: []))
        XCTAssertNil(board.errorMessage)
        XCTAssertTrue(board.isHealthy)
        XCTAssertFalse(board.showsHomeAlertBanner)
    }
}
