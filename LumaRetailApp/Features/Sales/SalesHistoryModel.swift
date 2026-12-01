import Combine
import Foundation
import LumaStore

/// The Penjualan tab: newest committed sales, each row opening its D18 detail,
/// plus the day's figures that Beranda (D04) and Penjualan (D20) share.
/// Period filters arrive in a later step of story 4.1.
@MainActor
final class SalesHistoryModel: ObservableObject {
    @Published private(set) var summaries: [SaleSummary] = []
    /// Today in the shop's time zone, read once for both screens (RPT-01), so
    /// the same fixture cannot show two different totals.
    @Published private(set) var today: SalesDay?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let store: any SaleStore
    private var generation = 0

    /// Enough rows for the first screen; 4.1 introduces paging and filters.
    private let pageSize = 50

    init(store: any SaleStore) {
        self.store = store
    }

    func load() async {
        generation += 1
        let token = generation
        isLoading = true
        defer {
            if token == generation {
                isLoading = false
            }
        }
        do {
            let found = try await store.recentSales(limit: pageSize)
            let day = try await store.todaysSalesDay()
            guard token == generation else { return }
            summaries = found
            today = day
            errorMessage = nil
        } catch {
            guard token == generation else { return }
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Daftar penjualan gagal dimuat. Coba lagi."
            )
        }
    }

    func receiptModel(for summary: SaleSummary) -> ReceiptModel {
        ReceiptModel(store: store, saleID: summary.id)
    }

    /// D18 for one row. The sheet reloads the list when it closes, because a
    /// void changes the row's marker.
    func detailModel(for summary: SaleSummary) -> SaleDetailModel {
        SaleDetailModel(store: store, saleID: summary.id)
    }
}
