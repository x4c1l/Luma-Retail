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

    /// Adds a quantity in one of the product's units. The same product and unit
    /// merge into the existing line; the same product on another unit becomes a
    /// second line, which `cart_line_product_unit_unique` allows.
    func addToCart(
        productID: UUID,
        unitID: UUID,
        quantityThousandths: Int64
    ) async throws -> CartDraft

    /// Replaces the quantity of one line, in that line's own unit. The base unit
    /// accepts the product's increment steps, including fractions such as 0,5
    /// kg; an alternative unit accepts whole units only.
    ///
    /// A nominal discount that no longer fits the new subtotal is dropped in the
    /// same transaction, and the returned draft sets `discountDropped` so the
    /// screen can say so once (LR-3.1 QA S1).
    func setCartLineQuantity(lineID: UUID, quantityThousandths: Int64) async throws -> CartDraft

    /// Moves a line to another unit of the same product. Refused unless the
    /// line's base quantity is an exact whole number of that unit, so the stock
    /// the sale books never changes behind the cashier.
    ///
    /// The new unit brings its own price, so a nominal discount can stop
    /// fitting. It is dropped in the same transaction and the returned draft
    /// sets `discountDropped` so D14 says so once, exactly like a quantity
    /// change (LR-3.4).
    func setCartLineUnit(lineID: UUID, unitID: UUID) async throws -> CartDraft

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
