import Combine
import Foundation
import LumaStore

/// The Penjualan tab (D20) and the day's figures Beranda (D04) shares.
///
/// One model owns three reads:
/// - `today`: today in the shop's time zone, the same value D04 shows.
/// - `summary` + `activity`: the selected D21 window and its date-grouped rows.
///   Search filters the rows only; the totals never change with a query.
/// - `summaries`: the newest sales for Beranda's activity strip.
///
/// Changing `period` never touches `today`, so a different Penjualan window
/// cannot move D04's numbers.
@MainActor
final class SalesHistoryModel: ObservableObject {
    // MARK: Beranda and today

    @Published private(set) var summaries: [SaleSummary] = []
    /// Today in the shop's time zone, read once for both screens (RPT-01), so
    /// the same fixture cannot show two different totals.
    @Published private(set) var today: SalesDay?
    @Published private(set) var todayError: String?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    // MARK: D20 window (D21)

    @Published private(set) var period: SalesPeriod = .today
    @Published var searchText = ""
    @Published private(set) var range: SalesPeriodRange?
    @Published private(set) var summary: SalesPeriodSummary?
    @Published private(set) var activity: [SalesActivityDay] = []
    @Published private(set) var periodError: String?
    @Published private(set) var activityError: String?
    @Published private(set) var isLoadingActivity = false

    private let store: any SaleStore
    private var todayGeneration = 0
    private var activityGeneration = 0
    private var recentGeneration = 0
    /// The query the current `activity` was read for, so a view task that fires
    /// with an unchanged search text does not re-read the window.
    private var activityQuery: String? = ""

    /// Enough rows for Beranda's five-item strip.
    private let pageSize = 50

    init(store: any SaleStore) {
        self.store = store
    }

    /// True when the owner typed something into D20's search field.
    var hasSearch: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What D20's card renders: today's shared day for `Hari ini`, otherwise
    /// the selected window in the same shape.
    var cardDay: SalesDay? {
        period == .today ? today : summary?.cardDay
    }

    /// A failed first read reaches the card, so it cannot spin forever
    /// (Sentinel finding on the stage-2 candidate).
    var cardError: String? {
        period == .today ? todayError : periodError
    }

    var cardTitle: String { period.cardTitle }

    var cardCancellationTitle: String { period.cancellationTitle }

    var cardQuietMessage: String {
        period == .all ? "Belum ada penjualan tercatat." : "Belum ada penjualan di periode ini."
    }

    /// The readable range under the card title. Today shows the date, a window
    /// shows both ends, and all time starts at the oldest recorded date.
    var cardDateLabel: String? {
        switch period {
        case .today:
            guard let key = today?.businessDate ?? range?.startDate else { return nil }
            return SalesDayCard.dayText(key)
        case .week, .month:
            guard let range else { return nil }
            return "\(SalesDayCard.dayText(range.startDate)) – \(SalesDayCard.dayText(range.endDate))"
        case .all:
            guard let range, range.startDate != range.endDate else { return nil }
            return "Sejak \(SalesDayCard.dayText(range.startDate))"
        }
    }

    var isVoidOnlyPeriod: Bool {
        period != .today && (summary?.isVoidOnly ?? false)
    }

    // MARK: Loading

    /// Reads every part D04 and D20 need. Called on appear, pull-to-refresh and
    /// after a sale, a void or a period change.
    func load() async {
        await loadToday()
        await loadPeriod()
        await loadRecent()
    }

    /// Today's figures only, shared with Beranda.
    func loadToday() async {
        todayGeneration += 1
        let token = todayGeneration
        do {
            let day = try await store.todaysSalesDay()
            guard token == todayGeneration else { return }
            today = day
            todayError = nil
        } catch {
            guard token == todayGeneration else { return }
            todayError = StoreErrorMessage.text(
                for: error,
                fallback: "Ringkasan hari ini gagal dimuat. Coba lagi."
            )
        }
    }

    /// The D21 window, its totals and its date-grouped activity.
    func loadPeriod() async {
        activityGeneration += 1
        let token = activityGeneration
        let selectedPeriod = period
        let query = searchText
        activityQuery = query
        isLoadingActivity = true
        defer {
            if token == activityGeneration {
                isLoadingActivity = false
            }
        }

        do {
            let foundRange = try await store.salesPeriodRange(selectedPeriod, now: Date())
            let foundSummary = try await store.salesSummary(foundRange)
            let foundActivity = try await store.salesActivity(foundRange, matching: query)
            guard token == activityGeneration else { return }
            range = foundRange
            summary = foundSummary
            activity = foundActivity
            periodError = nil
            activityError = nil
        } catch {
            guard token == activityGeneration else { return }
            let message = StoreErrorMessage.text(
                for: error,
                fallback: "Daftar penjualan gagal dimuat. Coba lagi."
            )
            periodError = message
            activityError = message
        }
    }

    /// Beranda's newest transactions, whatever day they were recorded.
    private func loadRecent() async {
        recentGeneration += 1
        let token = recentGeneration
        isLoading = true
        defer {
            if token == recentGeneration {
                isLoading = false
            }
        }
        do {
            let found = try await store.recentSales(limit: pageSize)
            guard token == recentGeneration else { return }
            summaries = found
            errorMessage = nil
        } catch {
            guard token == recentGeneration else { return }
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Daftar penjualan gagal dimuat. Coba lagi."
            )
        }
    }

    /// D21 selection. Dismissing the sheet without a choice changes nothing,
    /// and this never touches `today`, so D04 keeps its own numbers.
    func selectPeriod(_ newPeriod: SalesPeriod) {
        guard newPeriod != period else { return }
        period = newPeriod
        Task { await loadPeriod() }
    }

    /// Re-reads after a typed query, once the view's debounce has settled. An
    /// unchanged query is skipped: the list is already the answer for it.
    func applySearch() async {
        guard searchText != activityQuery else { return }
        await loadPeriod()
    }

    func receiptModel(for summary: SaleSummary) -> ReceiptModel {
        ReceiptModel(store: store, saleID: summary.id)
    }

    /// D18 for one row. The sheet reloads the list when it closes, because a
    /// void changes the row's marker.
    func detailModel(for summary: SaleSummary) -> SaleDetailModel {
        SaleDetailModel(store: store, saleID: summary.id)
    }

    /// A void entry opens the same D18 as its sale, so the original receipt and
    /// the cancellation stay traceable from the date the void was posted.
    func detailModel(for voided: VoidedSale) -> SaleDetailModel {
        SaleDetailModel(store: store, saleID: voided.saleID)
    }
}
