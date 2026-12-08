import Combine
import Foundation
import LumaDomain
import LumaStore

/// D16 state: the tender choice, the manual QRIS confirmation, the saving guard
/// and the saved sale.
///
/// The view only reads this model and forwards taps. The checkout key belongs
/// here, so a retry after a failed write reuses it and the store returns the
/// same sale instead of writing a second one. The cart is refreshed by
/// `CartModel` after a commit, so the screen behind this one is already empty.
@MainActor
final class PaymentModel: ObservableObject {
    /// One checkout attempt moves from editing to saving to saved, or back to
    /// editing with an Indonesian message and an untouched cart.
    enum Phase: Equatable {
        case editing
        case saving
        case saved(Sale)
    }

    @Published var method: PaymentMethod = .cash
    @Published var qrisConfirmed = false
    @Published private(set) var phase: Phase = .editing
    @Published private(set) var errorMessage: String?

    /// Idempotency key for this checkout. Constant across retries in this
    /// screen; a fresh sale takes a fresh key.
    let checkoutID: UUID

    private let cart: CartModel
    private var isSaving = false

    init(cart: CartModel, checkoutID: UUID = UUID()) {
        self.cart = cart
        self.checkoutID = checkoutID
    }

    /// The final amount due: subtotal minus discount plus PPN (D16).
    var total: Money { cart.total }
    var subtotal: Money { cart.subtotal }
    var lineCount: Int { cart.lines.count }
    var isCartEmpty: Bool { cart.isEmpty }
    /// True only when a non-empty cart prices down to `Rp0` after discount.
    var isZeroDue: Bool { !cart.isEmpty && cart.total.isZero }
    var discountAmount: Money { cart.discountAmount }
    var isTaxed: Bool { cart.isTaxed }
    var taxRateBasisPoints: Int { cart.taxRateBasisPoints }
    var taxAmount: Money { cart.taxAmount }
    /// A pending repricing blocks payment: the cashier must confirm the new
    /// total on D14 first (LR-3.1).
    var isReviewPending: Bool { cart.isReviewPending }

    var savedSale: Sale? {
        if case .saved(let sale) = phase {
            return sale
        }
        return nil
    }

    /// Saving in progress: the screen disables the button and the dismissal.
    var isBusy: Bool {
        if case .saving = phase {
            return true
        }
        return false
    }

    /// QRIS above zero only settles after the owner confirms receipt. A zero
    /// total on a filled cart needs no method at all; an empty cart cannot save.
    var canSave: Bool {
        guard !isBusy, savedSale == nil, !isReviewPending, !isCartEmpty else { return false }
        if isZeroDue { return true }
        return method == .cash || qrisConfirmed
    }

    var buttonTitle: String {
        if isBusy { return "Menyimpan…" }
        return "Simpan transaksi"
    }

    var settlementLabel: String {
        isZeroDue ? "Tanpa pembayaran" : method.displayName
    }

    var qrisConfirmationLabel: String {
        "Dana \(MoneyDisplay.rupiah(total)) sudah masuk"
    }

    /// A zero total cannot carry a method; switching away from QRIS resets the
    /// manual confirmation so returning to QRIS requires an explicit check.
    func selectMethod(_ next: PaymentMethod) {
        guard !isBusy, savedSale == nil, !isZeroDue else { return }
        method = next
        if next == .cash {
            qrisConfirmed = false
        }
    }

    func setQRISConfirmed(_ confirmed: Bool) {
        guard !isBusy, savedSale == nil, !isZeroDue, method == .qris else { return }
        qrisConfirmed = confirmed
    }

    func toggleQRISConfirmation() {
        setQRISConfirmed(!qrisConfirmed)
    }

    /// Commits the cart once. Repeated taps while saving are ignored here and
    /// again by `CartModel`, so two sales cannot be started from one screen.
    func save() async {
        guard canSave, !isSaving else { return }
        isSaving = true
        phase = .saving
        errorMessage = nil

        let request = CheckoutRequest(
            checkoutID: checkoutID,
            method: isZeroDue ? nil : method,
            confirmedAt: !isZeroDue && method == .qris ? Date() : nil
        )

        let result = await cart.checkout(request)
        isSaving = false
        switch result {
        case .saved(let sale):
            phase = .saved(sale)
        case .failed(let message):
            phase = .editing
            errorMessage = message
        }
    }
}
