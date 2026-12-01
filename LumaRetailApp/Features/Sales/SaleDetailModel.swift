import Combine
import Foundation
import LumaStore

/// D18 state for one sale: the stored facts, the void reason and the void call.
///
/// Nothing here recomputes money. The total shown is the total stored at
/// checkout, and a void only flips the status. Every figure D18 prints comes
/// from `store.sale(id:)`.
@MainActor
final class SaleDetailModel: ObservableObject {
    @Published private(set) var sale: Sale?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published var voidReason = ""
    @Published private(set) var isVoiding = false
    @Published private(set) var voidErrorMessage: String?

    private let store: any SaleStore
    private let saleID: UUID
    /// One key per cancellation attempt. A retry after a failed write reuses it,
    /// so a void that actually landed comes back as the recorded void instead of
    /// a second cancellation.
    private var operationKey = UUID()

    init(store: any SaleStore, saleID: UUID) {
        self.store = store
        self.saleID = saleID
    }

    /// True only for a paid sale with a reason that survives trimming.
    var canConfirmVoid: Bool {
        guard !isVoiding, sale?.status == .paid else { return false }
        return !voidReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isVoided: Bool {
        sale?.isVoided ?? false
    }

    func load() async {
        isLoading = sale == nil
        defer { isLoading = false }
        do {
            let found = try await store.sale(id: saleID)
            sale = found
            errorMessage = found == nil
                ? "Penjualan tidak ditemukan di perangkat ini."
                : nil
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Detail penjualan gagal dimuat. Coba lagi."
            )
        }
    }

    /// Voids the sale and returns true when the store confirms it is voided.
    func confirmVoid() async -> Bool {
        guard canConfirmVoid else { return false }
        isVoiding = true
        defer { isVoiding = false }
        do {
            sale = try await store.voidSale(
                VoidSaleRequest(
                    saleID: saleID,
                    operationKey: operationKey,
                    reason: voidReason
                )
            )
            voidReason = ""
            voidErrorMessage = nil
            // The next cancellation of another sale starts from a fresh key.
            operationKey = UUID()
            return true
        } catch {
            voidErrorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Pembatalan gagal disimpan. Coba lagi."
            )
            // A retry may have landed before the error was reported. Re-reading
            // keeps the screen honest instead of offering the button again.
            await load()
            return false
        }
    }

    func receiptModel() -> ReceiptModel {
        ReceiptModel(store: store, saleID: saleID, initial: sale)
    }
}
