import Combine
import Foundation
import LumaDomain
import LumaStore

/// D17 receipt state. It only reads a committed sale; nothing here writes to
/// the store, so opening a receipt never changes stock, prices or shop data.
@MainActor
final class ReceiptModel: ObservableObject {
    @Published private(set) var sale: Sale?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let store: any SaleStore
    private let saleID: UUID
    private var generation = 0

    init(store: any SaleStore, saleID: UUID, initial: Sale? = nil) {
        self.store = store
        self.saleID = saleID
        self.sale = initial
    }

    var settlementText: String {
        sale?.payment.method?.displayName ?? "Tanpa pembayaran"
    }

    var statusBannerTitle: String {
        sale?.isVoided == true ? "Transaksi dibatalkan" : "Transaksi tersimpan"
    }

    /// Re-reads the sale from the database. The receipt is built from stored
    /// rows only, even when a caller already has the sale object.
    func load() async {
        generation += 1
        let token = generation
        isLoading = sale == nil
        defer {
            if token == generation {
                isLoading = false
            }
        }
        do {
            let found = try await store.sale(id: saleID)
            guard token == generation else { return }
            if let found {
                sale = found
                errorMessage = nil
            } else {
                errorMessage = "Struk tidak ditemukan di perangkat ini."
            }
        } catch {
            guard token == generation else { return }
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Struk gagal dimuat. Coba lagi."
            )
        }
    }
}
