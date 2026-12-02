import Foundation

/// The checkout surface the payment screen depends on.
///
/// `LumaStore` is the only conformance and the only writer, so the whole
/// checkout runs on the existing single connection inside one transaction.
public protocol SaleStore: Sendable {
    /// Commits the cart as one paid sale: sale, line snapshots, settlement,
    /// stock movements and balances, then empties the cart. A repeated
    /// `checkoutID` returns the recorded sale without writing anything.
    func checkout(_ request: CheckoutRequest) async throws -> Sale

    /// Reads one committed sale with its lines and settlement. A receipt is
    /// rendered only from this; nothing is written.
    func sale(id: UUID) async throws -> Sale?

    /// Fully voids a paid sale (SAL-06): verifies the status, records the void
    /// with its reason and posting date, reverses every original stock movement
    /// and marks the sale `voided`, all in one transaction. Money is never
    /// recalculated. A repeated `operationKey` returns the recorded void.
    func voidSale(_ request: VoidSaleRequest) async throws -> Sale

    /// Newest first, for Beranda's recent activity. Penjualan reads the
    /// period-filtered activity below.
    func recentSales(limit: Int) async throws -> [SaleSummary]

    /// One business day of recorded sales and the voids posted on it, for the
    /// Beranda summary and Penjualan (RPT-01, story 4.1). Read-only.
    func salesDay(_ businessDate: String) async throws -> SalesDay

    /// The same figures for today in the shop's time zone, so Beranda and
    /// Penjualan cannot disagree about the day. Read-only.
    func todaysSalesDay() async throws -> SalesDay

    /// The inclusive business-date window for D21, in the shop's time zone with
    /// a Monday week start. Read-only.
    func salesPeriodRange(_ period: SalesPeriod, now: Date) async throws -> SalesPeriodRange

    /// Recorded sales and posted voids for one window, using the same money
    /// rules as `salesDay`. Read-only.
    func salesSummary(_ range: SalesPeriodRange) async throws -> SalesPeriodSummary

    /// D20 activity grouped by business date. `search` filters the rows only
    /// and never changes the window totals. Read-only.
    func salesActivity(
        _ range: SalesPeriodRange,
        matching search: String?
    ) async throws -> [SalesActivityDay]
}
