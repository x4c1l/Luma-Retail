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

    /// Reads one committed sale, for the receipt and for recovery.
    func sale(id: UUID) async throws -> Sale?
}
