import Foundation

/// Errors raised by the local store.
public enum StoreError: Error, Equatable, Sendable {
    /// SQLite returned a failure code.
    case sqlite(code: Int32, message: String)
    /// The database already holds a different shop. Luma Retail keeps exactly
    /// one shop per installation.
    case shopAlreadyExists
    /// A value does not satisfy a stored constraint or a field rule.
    case invalidValue(String)
    /// The shop profile has not been created yet.
    case shopNotConfigured
    /// No product exists with that identifier.
    case productNotFound
    /// Another active product or unit already owns this barcode.
    case duplicateBarcode(String)
    /// No cart line exists with that identifier.
    case cartLineNotFound
    /// The product cannot be added to a new sale: it is archived or has no
    /// active base unit.
    case productNotSellable
    /// Checkout needs at least one cart line.
    case cartEmpty
    /// A sale above zero needs a tender method.
    case paymentMethodRequired
    /// QRIS only settles after the owner confirms receipt.
    case manualConfirmationRequired
    /// The base increment cannot change while the product has cart lines.
    case incrementLockedByCart
    /// A price or the PPN setting changed while the cart was open. The owner
    /// confirms the recalculated total before it is paid (LR-3.1).
    case pricingReviewPending
    /// No unit exists with that identifier.
    case unitNotFound
    /// The product already has a unit with that label.
    case duplicateUnitLabel(String)
    /// A cart line still uses this unit, so it cannot be archived or have its
    /// factor rewritten underneath the open cart.
    case unitInUseByCart
    /// The unit exists but cannot be sold: archived or without a price.
    case unitNotSellable(String)
    /// A stock count was taken against a balance that has since changed, so the
    /// owner recounts instead of overwriting the newer movement (D11).
    case stockChangedSinceCount
    /// No sale exists with that identifier.
    case saleNotFound
    /// The sale is already voided, and the request carried a different
    /// operation key than the recorded void.
    case saleAlreadyVoided
}
