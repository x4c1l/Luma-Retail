import Foundation
import LumaDomain

/// The cart surface the product screens depend on.
///
/// `LumaStore` is the production conformance and the only writer, so every
/// mutation is serialized on the existing single connection.
public protocol CartStore: Sendable {
    /// The active draft with live catalog data, or an empty draft when nothing
    /// has been added yet. Never creates rows.
    func currentCart() async throws -> CartDraft

    /// Adds a base quantity of a product, snapshotting its current unit price.
    /// The same product and unit merge into the existing line.
    func addToCart(productID: UUID, quantityThousandths: Int64) async throws -> CartDraft

    /// Replaces the quantity of one line. Rejects values below or off the
    /// product's base increment.
    func setCartLineQuantity(lineID: UUID, quantityThousandths: Int64) async throws -> CartDraft

    /// Removes one line, including a line whose product was archived.
    func removeCartLine(lineID: UUID) async throws -> CartDraft

    /// Removes every line and keeps the draft row, so the draft id stays stable.
    func clearCart() async throws -> CartDraft

    /// Selects the transaction discount, or clears it with `.none`. The choice
    /// is validated against the current subtotal before it is stored, and a new
    /// type replaces the previous one (SAL-02).
    func setCartDiscount(_ discount: Discount) async throws -> CartDraft

    /// Recalculates the cart with the current catalog prices and shop PPN
    /// setting after the owner confirmed the new total. Lines and the draft are
    /// kept; only the snapshots move (LR-3.1).
    func confirmCartPricing() async throws -> CartDraft
}
