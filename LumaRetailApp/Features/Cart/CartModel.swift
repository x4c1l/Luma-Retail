import Combine
import Foundation
import LumaDomain
import LumaStore

/// Cart state for D14 and the two Jual Cepat entry points.
///
/// Views never touch the store directly. Every mutation goes through
/// `LumaStore` on the single writer and the returned draft replaces local
/// state, so the screen always shows what is persisted.
@MainActor
final class CartModel: ObservableObject {
    /// Outcome of one checkout attempt, for D16.
    enum CheckoutResult {
        case saved(Sale)
        case failed(String)
    }

    @Published private(set) var draft: CartDraft
    @Published var searchText = ""
    @Published private(set) var results: [ProductSummary] = []
    @Published private(set) var isBusy = false
    @Published private(set) var isCheckingOut = false
    @Published private(set) var isSearching = false
    @Published var errorMessage: String?
    /// One-shot notice for D14 when a nominal discount no longer fitted the
    /// cart (LR-3.1 QA S1). It never shares `errorMessage`, which every change
    /// clears, and it is dismissed by the owner or by the next cart change.
    @Published private(set) var discountNotice: String?
    /// True when the cart could not be re-read after a committed sale. The sale
    /// is saved; the next load refreshes the lines.
    @Published private(set) var needsCartReload = false

    private let store: any ProductStore & CartStore & SaleStore
    private var loadGeneration = 0
    private var searchGeneration = 0

    init(store: any ProductStore & CartStore & SaleStore) {
        self.store = store
        self.draft = CartDraft(
            id: UUID(),
            updatedAt: Date(),
            lines: [],
            subtotal: .zero,
            total: .zero
        )
    }

    var lines: [CartLine] { draft.lines }
    var total: Money { draft.total }
    var subtotal: Money { draft.subtotal }
    var isEmpty: Bool { draft.isEmpty }
    /// Selection shown on D14 and D15; `.none` when nothing is applied.
    var discount: Discount { draft.discount }
    /// Rupiah removed by `discount`.
    var discountAmount: Money { draft.discountAmount }
    /// PPN rate this cart is priced with; zero means PPN is off.
    var taxRateBasisPoints: Int { draft.taxRateBasisPoints }
    var taxBase: Money { draft.taxBase }
    var taxAmount: Money { draft.taxAmount }
    var isTaxed: Bool { draft.isTaxed }
    /// What changed since the cart was priced, if anything.
    var review: CartReview { draft.review }
    var isReviewPending: Bool { draft.review.needsReview }

    var isQuerying: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Loads the persisted draft. A stale response or a read overlapped by an
    /// active cart mutation never overwrites the newer draft.
    func load() async {
        guard !isBusy, !isCheckingOut else { return }
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let loaded = try await store.currentCart()
            guard generation == loadGeneration, !isBusy, !isCheckingOut else { return }
            draft = loaded
            needsCartReload = false
            errorMessage = nil
            // A fresh read carries no one-shot signal; a notice about a
            // discount dropped before the reload must not come back.
            discountNotice = nil
        } catch {
            guard generation == loadGeneration, !isBusy, !isCheckingOut else { return }
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Keranjang gagal dimuat. Coba lagi."
            )
        }
    }

    /// Search across name and barcode, active products only.
    func search() async {
        searchGeneration += 1
        let generation = searchGeneration
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            results = []
            isSearching = false
            return
        }

        isSearching = true
        do {
            let found = try await store.listProducts(
                ProductQuery(search: term, filter: .active)
            )
            guard generation == searchGeneration else { return }
            results = found
            errorMessage = nil
        } catch {
            guard generation == searchGeneration else { return }
            results = []
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Pencarian gagal. Coba lagi."
            )
        }
        if generation == searchGeneration {
            isSearching = false
        }
    }

    func clearSearch() {
        searchGeneration += 1
        searchText = ""
        results = []
        isSearching = false
    }

    /// Adds one increment of a product, or merges it into its existing line.
    func add(_ product: ProductSummary) async {
        _ = await addOne(product)
    }

    /// Adds exactly one base increment for a scanned product and returns the
    /// message to show when the add failed.
    func addScan(_ product: ProductSummary) async -> String? {
        await addOne(product)
    }

    /// Adds exactly one step of the specific unit linked to the scanned barcode
    /// (`product.baseIncrement` for base units, `1` whole unit for alternative units)
    /// and returns the updated draft or the Indonesian failure text.
    func addScan(
        product: ProductSummary,
        linkedUnit: BarcodeLinkedUnit
    ) async -> ScanCartAddOutcome {
        guard !isBusy, !isCheckingOut else { return .failed("Tunggu sebentar.") }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            let next = try await store.addToCart(
                productID: product.id,
                unitID: linkedUnit.id,
                quantityThousandths: linkedUnit.saleStep.thousandths
            )
            draft = next
            errorMessage = nil
            return .added(next)
        } catch {
            let message = StoreErrorMessage.text(
                for: error,
                fallback: "Produk gagal ditambahkan ke keranjang."
            )
            errorMessage = message
            return .failed(message)
        }
    }

    /// Reverses the single-step cart addition shown on Stitch D12's `#scan-match`
    /// `Batal` control. Decrements the matched unit line when its quantity exceeds
    /// `addedThousandths`, or removes the line when it matches `addedThousandths`.
    func undoScanAddition(_ record: ScanAddedRecord) async -> String? {
        guard let line = draft.lines.first(where: {
            $0.productID == record.productID && $0.productUnitID == record.unitID
        }) else {
            return nil
        }
        let remaining = line.quantity.thousandths - record.addedThousandths
        if remaining > 0 {
            return await setQuantity(lineID: line.id, thousandths: remaining)
        }
        await remove(line)
        return errorMessage
    }

    private func addOne(_ product: ProductSummary) async -> String? {
        guard !isBusy, !isCheckingOut else { return "Tunggu sebentar." }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            draft = try await store.addToCart(
                productID: product.id,
                quantityThousandths: product.baseIncrement.thousandths
            )
            errorMessage = nil
            return nil
        } catch {
            let message = StoreErrorMessage.text(
                for: error,
                fallback: "Produk gagal ditambahkan ke keranjang."
            )
            errorMessage = message
            return message
        }
    }

    /// Applies a draft returned by the store and reports a dropped nominal
    /// discount once.
    ///
    /// Every cart mutation stores its draft through here, so a path cannot
    /// commit a smaller subtotal and forget the notice D14 has to show. The
    /// flag itself is not stored: the next read reports `false` (S1).
    private func apply(_ next: CartDraft) {
        draft = next
        if next.discountDropped {
            discountNotice = "Diskon dihapus karena melebihi subtotal."
        }
    }

    /// Sets an exact quantity. Returns the message to show on the row, or nil.
    func setQuantity(lineID: UUID, thousandths: Int64) async -> String? {
        guard !isBusy, !isCheckingOut else { return "Tunggu sebentar." }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            apply(
                try await store.setCartLineQuantity(
                    lineID: lineID,
                    quantityThousandths: thousandths
                )
            )
            errorMessage = nil
            return nil
        } catch {
            return StoreErrorMessage.text(
                for: error,
                fallback: "Kuantitas gagal diubah."
            )
        }
    }

    /// The owner has read the dropped-discount notice. Nothing else changes.
    func dismissDiscountNotice() {
        discountNotice = nil
    }

    /// Moves a line to another unit of the same product, keeping the stock the
    /// sale books. Returns the row message, or nil.
    func setUnit(_ line: CartLine, unitID: UUID) async -> String? {
        guard line.productUnitID != unitID else { return nil }
        guard !isBusy, !isCheckingOut else { return "Tunggu sebentar." }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            apply(try await store.setCartLineUnit(lineID: line.id, unitID: unitID))
            errorMessage = nil
            return nil
        } catch {
            return StoreErrorMessage.text(
                for: error,
                fallback: "Satuan baris gagal diubah."
            )
        }
    }

    /// Steps a line by its own increment. Returns the row message, or nil.
    func step(_ line: CartLine, by steps: Int) async -> String? {
        let delta = Int64(steps) * line.increment.thousandths
        let (next, overflow) = line.quantity.thousandths.addingReportingOverflow(delta)
        guard !overflow else {
            return "Kuantitas terlalu besar."
        }
        return await setQuantity(lineID: line.id, thousandths: next)
    }

    func remove(_ line: CartLine) async {
        guard !isBusy, !isCheckingOut else { return }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            draft = try await store.removeCartLine(lineID: line.id)
            errorMessage = nil
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Baris gagal dihapus. Coba lagi."
            )
        }
    }

    /// Applies a validated discount selection and returns the row message, or
    /// nil. The store recomputes the total; the screen never does.
    func applyDiscount(_ discount: Discount) async -> String? {
        guard !isBusy, !isCheckingOut else { return "Tunggu sebentar." }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            draft = try await store.setCartDiscount(discount)
            errorMessage = nil
            return nil
        } catch {
            return StoreErrorMessage.text(
                for: error,
                fallback: "Diskon gagal disimpan. Coba lagi."
            )
        }
    }

    /// Removes the discount. A zero discount is stored as no selection.
    func clearDiscount() async -> String? {
        await applyDiscount(.none)
    }

    /// The owner confirmed the recalculated total after a price or PPN change.
    func confirmPricing() async -> String? {
        guard !isBusy, !isCheckingOut else { return "Tunggu sebentar." }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            draft = try await store.confirmCartPricing()
            errorMessage = nil
            return nil
        } catch {
            return StoreErrorMessage.text(
                for: error,
                fallback: "Total baru gagal dihitung. Coba lagi."
            )
        }
    }

    /// Receipt screen state for a committed sale. The view gets a model, never
    /// the store.
    func receiptModel(for sale: Sale) -> ReceiptModel {
        ReceiptModel(store: store, saleID: sale.id, initial: sale)
    }

    /// Commits the cart as one sale. A retry must reuse the same checkout key;
    /// a saved sale empties the draft in local state too.
    func checkout(_ request: CheckoutRequest) async -> CheckoutResult {
        guard !isCheckingOut else {
            return .failed("Penyimpanan masih berjalan. Tunggu sebentar.")
        }
        loadGeneration += 1
        isCheckingOut = true
        defer { isCheckingOut = false }

        do {
            let sale = try await store.checkout(request)
            // The sale is committed at this point. Refreshing the cart is a
            // convenience: a failed read must never turn a saved sale into an
            // error screen. The local lines are dropped, and the next load
            // re-reads the cart.
            do {
                draft = try await store.currentCart()
                needsCartReload = false
            } catch {
                draft = CartDraft.emptied(id: draft.id, updatedAt: Date())
                needsCartReload = true
            }
            errorMessage = nil
            discountNotice = nil
            return .saved(sale)
        } catch {
            let message = StoreErrorMessage.text(
                for: error,
                fallback: "Penjualan belum tersimpan. Coba lagi."
            )
            errorMessage = message
            return .failed(message)
        }
    }

    func clear() async {
        guard !isBusy, !isCheckingOut else { return }
        loadGeneration += 1
        isBusy = true
        defer { isBusy = false }
        discountNotice = nil
        do {
            draft = try await store.clearCart()
            errorMessage = nil
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Keranjang gagal dikosongkan. Coba lagi."
            )
        }
    }
}
