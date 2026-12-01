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

    /// Newest first, for the Penjualan list that opens a receipt. Period
    /// filters and summaries arrive in 4.1.
    func recentSales(limit: Int) async throws -> [SaleSummary]
}
