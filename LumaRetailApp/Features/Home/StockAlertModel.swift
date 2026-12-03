import Combine
import Foundation
import LumaStore

/// The stock warning (story 4.3, STK-04) behind Beranda D04 and D05.
///
/// One model owns one read: the active products whose recorded balance is
/// below zero, straight from `productsWithNegativeBalance`. The board holds
/// the state, so a failed read is "Peringatan stok gagal dimuat" with a retry,
/// never "Stok terkendali", and a slow refresh cannot overwrite a newer answer.
/// The D04 snippet and the D05 list both render from this one source, so
/// resolving a product on one screen clears it on the other.
@MainActor
final class StockAlertModel: ObservableObject {
    @Published private(set) var board = StockAlertBoard()

    private let store: any StockStore

    init(store: any StockStore) {
        self.store = store
    }

    var phase: StockAlertBoard.Phase { board.phase }

    var products: [ProductSummary] { board.products }

    var alertCount: Int { board.alertCount }

    var isHealthy: Bool { board.isHealthy }

    var showsHomeAlertBanner: Bool { board.showsHomeAlertBanner }

    var errorMessage: String? { board.errorMessage }

    /// Reads the negative balances again. A failure empties the list and names
    /// the error; it never claims the stock is controlled.
    func load() async {
        let ticket = board.beginRead()
        do {
            let found = try await store.productsWithNegativeBalance()
            board.finishRead(ticket, with: found)
        } catch {
            board.failRead(
                ticket,
                message: StoreErrorMessage.text(
                    for: error,
                    fallback: "Peringatan stok gagal dimuat. Coba lagi."
                )
            )
        }
    }

    /// The screen's first read: an already loaded or failed board keeps what it
    /// shows until the owner retries or a stock write fires `load()`.
    func loadIfNeeded() async {
        guard board.phase == .idle else { return }
        await load()
    }
}
