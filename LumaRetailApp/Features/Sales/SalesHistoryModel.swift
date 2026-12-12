import Combine
import Foundation
import LumaDomain
import LumaStore

/// The Penjualan tab (D20), period picker subtitles (D21), and the day's figures
/// Beranda (D04) shares.
///
/// One model owns three reads:
/// - `today`: today in the shop's time zone, the same value D04 shows.
/// - `board`: the selected D21 window, its totals and its date-grouped rows.
///   The board binds every shown value to the period and query it was read for,
///   so a slow or failed read can never put one period's money under another
///   period's title, and a typed query can never change a valid total.
/// - `summaries`: the newest sales for Beranda's activity strip.
///
/// Changing the period never touches `today`, so a different Penjualan window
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
    /// Historical sales readiness for D04 Beranda (distinguishes unread, failed,
    /// zero historical sales, and active/voided store history).
    @Published private(set) var homeSalesStatus: HomeJourneyBoard.SalesStatus = .idle

    // MARK: D20 window (D21)

    /// Everything D20 shows, already bound to the intent it was read for.
    @Published private(set) var board = SalesPeriodBoard()

    /// The search field's text. It becomes the list's intent only once the
    /// view's debounce has settled, so typing does not read on every keystroke.
    @Published var searchText = ""

    private let store: any SaleStore
    private var todayGeneration = 0
    private var recentGeneration = 0
    private var hasLoadedToday = false
    private var hasLoadedRecent = false

    /// Enough rows for Beranda's five-item strip.
    private let pageSize = 50

    init(store: any SaleStore) {
        self.store = store
    }

    // MARK: - What the screen shows

    var period: SalesPeriod { board.period }

    var activity: [SalesActivityDay] { board.activity }

    var activityError: String? { board.activityError }

    var isLoadingActivity: Bool { board.isLoadingActivity }

    /// True when the shown rows answer a search, which decides the "no matches"
    /// copy. It follows the applied query, not the field, so the message cannot
    /// describe text that was never read.
    var hasSearch: Bool {
        !board.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What D20's card renders: today's shared day for `Hari ini`, otherwise
    /// the selected window in the same shape. The window is `nil` while it loads
    /// and after a failure, so the card never shows another period's money.
    var cardDay: SalesDay? {
        period == .today ? today : board.summary?.cardDay
    }

    /// A failed read reaches the card, so it cannot spin forever and cannot keep
    /// the previous period's figures next to its own error.
    var cardError: String? {
        period == .today ? todayError : board.summaryError
    }

    var cardTitle: String { period.cardTitle }

    var cardCancellationTitle: String { period.cancellationTitle }

    var cardQuietMessage: String {
        period == .all ? "Belum ada penjualan tercatat." : "Belum ada penjualan di periode ini."
    }

    /// Subtitle under the top `Penjualan` header (`d20_penjualan/code.html:111`).
    var headerTransactionCountText: String {
        guard let day = cardDay else {
            return cardError != nil ? "Ringkasan belum tersedia" : "Memuat transaksi…"
        }
        return Self.transactionCountText(day.saleCount)
    }

    static func transactionCountText(_ count: Int) -> String {
        switch count {
        case 0: return "Belum ada transaksi tercatat"
        case 1: return "1 transaksi tercatat"
        default: return "\(count) transaksi tercatat"
        }
    }

    /// The readable range under the card title. Today shows the date, a window
    /// shows both ends, and all time starts at the oldest recorded date.
    var cardDateLabel: String? {
        switch period {
        case .today:
            guard let key = today?.businessDate else { return nil }
            return Self.dayText(key)
        case .week, .month:
            guard let range = board.summary?.range else { return nil }
            return "\(Self.dayText(range.startDate)) – \(Self.dayText(range.endDate))"
        case .all:
            guard let range = board.summary?.range, range.startDate != range.endDate else {
                return nil
            }
            return "Sejak \(Self.dayText(range.startDate))"
        }
    }

    /// `2026-12-01` reads as `1 Des 2026` without a formatter, so the card
    /// cannot drift with the device locale or time zone.
    static func dayText(_ businessDate: String) -> String {
        let parts = businessDate.split(separator: "-")
        guard parts.count == 3,
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month) else {
            return businessDate
        }
        let months = [
            "Jan", "Feb", "Mar", "Apr", "Mei", "Jun",
            "Jul", "Agu", "Sep", "Okt", "Nov", "Des"
        ]
        return "\(day) \(months[month - 1]) \(parts[0])"
    }

    /// Deterministic subtitle for each D21 `PeriodPickerSheet` row (`d21_pilih_periode/code.html:124-150`),
    /// anchored to the shop's own `today.businessDate` (`yyyy-MM-dd`) so device time zones cannot drift it.
    func periodOptionSubtitle(_ option: SalesPeriod) -> String {
        Self.periodOptionSubtitle(option, referenceBusinessDate: today?.businessDate)
    }

    static func periodOptionSubtitle(_ option: SalesPeriod, referenceBusinessDate: String?) -> String {
        switch option {
        case .today:
            guard let referenceBusinessDate else { return "Hari berjalan di zona waktu toko" }
            return ProductFormat.heroDayText(referenceBusinessDate)
        case .week:
            guard let referenceBusinessDate,
                  let span = weekSpanText(for: referenceBusinessDate) else {
                return "Senin sampai hari ini"
            }
            return span
        case .month:
            guard let referenceBusinessDate,
                  let monthYear = fullMonthYearText(for: referenceBusinessDate) else {
                return "Bulan berjalan"
            }
            return monthYear
        case .all:
            return "Sejak toko mulai dipakai"
        }
    }

    private static func weekSpanText(for businessDate: String) -> String? {
        guard let parsed = parseBusinessDate(businessDate) else { return nil }
        let months = ["Jan", "Feb", "Mar", "Apr", "Mei", "Jun", "Jul", "Agu", "Sep", "Okt", "Nov", "Des"]
        let weekdays = ["Min", "Sen", "Sel", "Rab", "Kam", "Jum", "Sab"]
        let weekday = parsed.calendar.component(.weekday, from: parsed.date) // 1 = Sun, 2 = Mon ... 7 = Sat
        let daysSinceMonday = (weekday + 5) % 7
        guard let monday = parsed.calendar.date(byAdding: .day, value: -daysSinceMonday, to: parsed.date) else {
            return nil
        }
        let mDay = parsed.calendar.component(.day, from: monday)
        let mMonth = parsed.calendar.component(.month, from: monday)
        guard (1...12).contains(mMonth) else { return nil }

        let endWeekday = weekdays[weekday - 1]
        let endDayText = String(format: "%02d", parsed.day)
        let endMonthText = months[parsed.month - 1]
        if daysSinceMonday == 0 {
            return "Sen, \(endDayText) \(endMonthText) \(parsed.year)"
        }
        let startDayText = String(format: "%02d", mDay)
        let startMonthText = months[mMonth - 1]
        return "Sen – \(endWeekday), \(startDayText) \(startMonthText) – \(endDayText) \(endMonthText)"
    }

    private static func fullMonthYearText(for businessDate: String) -> String? {
        guard let parsed = parseBusinessDate(businessDate) else { return nil }
        let fullMonths = [
            "Januari", "Februari", "Maret", "April", "Mei", "Juni",
            "Juli", "Agustus", "September", "Oktober", "November", "Desember"
        ]
        return "\(fullMonths[parsed.month - 1]) \(parsed.year)"
    }

    private static func parseBusinessDate(
        _ businessDate: String
    ) -> (year: Int, month: Int, day: Int, date: Date, calendar: Calendar)? {
        let parts = businessDate.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return nil
        }
        return (year, month, day, date, calendar)
    }

    /// True when the shown window holds cancellations and no recorded sale.
    /// "Hari ini" uses the same rule as a longer window, so D20 shows one notice
    /// in every period without inventing a sale.
    var isVoidOnlyPeriod: Bool {
        let shown = period == .today ? today : board.summary?.cardDay
        return shown?.isVoidOnly ?? false
    }

    var voidOnlyTitle: String {
        period == .today ? "Hari ini hanya berisi pembatalan" : "Periode ini hanya berisi pembatalan"
    }

    // MARK: - Loading

    /// Reads every part D04 and D20 need. Called on appear, pull-to-refresh and
    /// after a sale, a void or a period change.
    ///
    /// Both D20 tickets are claimed before the first await, so the view's
    /// debounced search task sees a read already running for this period and
    /// this query instead of starting a second one.
    func load() async {
        let summaryTicket = board.beginSummaryRead()
        let activityTicket = board.beginActivityRead()
        await loadToday()
        await readSummary(summaryTicket)
        await readActivity(activityTicket)
        await loadRecent()
    }

    /// Beranda's own refresh: today's figures and the newest transactions.
    ///
    /// It never starts a D20 read. Beranda does not show a window, so a
    /// "Semua waktu" choice on Penjualan can no longer make the home screen
    /// re-read the whole history every time it appears or closes a sheet
    /// (Sentinel finding, stage 3). Penjualan keeps `load()` for its own screen.
    func loadHome() async {
        if !hasLoadedToday || !hasLoadedRecent || errorMessage != nil || todayError != nil {
            homeSalesStatus = .loading
        }
        await loadToday()
        await loadRecent()
    }

    /// Today's figures only, shared with Beranda. A failure clears the day
    /// instead of leaving yesterday's numbers behind its own error.
    func loadToday() async {
        todayGeneration += 1
        let token = todayGeneration
        do {
            let day = try await store.todaysSalesDay()
            guard token == todayGeneration else { return }
            today = day
            todayError = nil
            hasLoadedToday = true
            updateHomeSalesStatus()
        } catch {
            guard token == todayGeneration else { return }
            today = nil
            todayError = StoreErrorMessage.text(
                for: error,
                fallback: "Ringkasan hari ini gagal dimuat. Coba lagi."
            )
            hasLoadedToday = true
            updateHomeSalesStatus()
        }
    }

    /// Totals for the current period. The board drops the result when the
    /// period changed while the read was running.
    func loadPeriodSummary() async {
        await readSummary(board.beginSummaryRead())
    }

    private func readSummary(_ ticket: SalesPeriodBoard.SummaryTicket) async {
        do {
            let range = try await store.salesPeriodRange(ticket.period, now: Date())
            let found = try await store.salesSummary(range)
            board.finishSummaryRead(ticket, with: found)
        } catch {
            board.failSummaryRead(
                ticket,
                message: StoreErrorMessage.text(
                    for: error,
                    fallback: "Ringkasan periode gagal dimuat. Coba lagi."
                )
            )
        }
    }

    /// Rows for the current period and applied query. The totals are read by
    /// `loadPeriodSummary`, so a search never reaches them.
    func loadPeriodActivity() async {
        await readActivity(board.beginActivityRead())
    }

    private func readActivity(_ ticket: SalesPeriodBoard.ActivityTicket) async {
        do {
            let range = try await activityRange(for: ticket.period)
            let rows = try await store.salesActivity(range, matching: ticket.query)
            board.finishActivityRead(ticket, with: rows)
        } catch {
            board.failActivityRead(
                ticket,
                message: StoreErrorMessage.text(
                    for: error,
                    fallback: "Daftar penjualan gagal dimuat. Coba lagi."
                )
            )
        }
    }

    /// Beranda's newest transactions, whatever day they were recorded.
    func loadRecent() async {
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
            hasLoadedRecent = true
            updateHomeSalesStatus()
        } catch {
            guard token == recentGeneration else { return }
            summaries = []
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Daftar penjualan gagal dimuat. Coba lagi."
            )
            hasLoadedRecent = true
            updateHomeSalesStatus()
        }
    }

    private func updateHomeSalesStatus() {
        if let errorMessage {
            homeSalesStatus = .failed(errorMessage)
            return
        }
        guard hasLoadedRecent else {
            homeSalesStatus = .loading
            return
        }
        let recordedFromToday = (today?.saleCount ?? 0) > 0 || !(today?.voids.isEmpty ?? true)
        if !summaries.isEmpty || recordedFromToday {
            homeSalesStatus = .loaded(hasRecordedSales: true)
            return
        }
        if let todayError {
            homeSalesStatus = .failed(todayError)
            return
        }
        guard hasLoadedToday else {
            homeSalesStatus = .loading
            return
        }
        homeSalesStatus = .loaded(hasRecordedSales: false)
    }

    // MARK: - Intent

    /// D21 selection. The board drops the shown figures at once, so the card and
    /// the list render their loading state instead of the previous window's
    /// money. Dismissing the sheet without a choice changes nothing, and this
    /// never touches `today`, so D04 keeps its own numbers.
    func selectPeriod(_ newPeriod: SalesPeriod) {
        guard board.select(period: newPeriod) else { return }
        Task {
            await loadPeriodSummary()
            await loadPeriodActivity()
        }
    }

    /// Called on every keystroke, before the debounce. The rows shown belonged to
    /// the previous query, so they leave at once and no read that started before
    /// the text changed can publish into the new query's list.
    func noteQueryChanged() {
        board.search(searchText)
    }

    /// Reads the list for the applied query once the view's debounce settles. An
    /// unchanged query is skipped: the list is already the answer for it.
    func applySearch() async {
        guard board.needsActivityRead else { return }
        await loadPeriodActivity()
    }

    // MARK: - Retry

    /// Repeats the active period, through the same read the screen uses. For
    /// "Hari ini" that is the shared day D04 reads.
    func retryCard() async {
        if period == .today {
            await loadToday()
        } else {
            await loadPeriodSummary()
        }
        await loadPeriodActivity()
    }

    /// Repeats the list for the active period and applied query, leaving the
    /// valid totals where they are.
    func retryActivity() async {
        await loadPeriodActivity()
    }

    // MARK: - Rows

    /// The window already on screen when it belongs to the same period, so the
    /// rows and the totals describe one window; otherwise ask the store for it.
    private func activityRange(for period: SalesPeriod) async throws -> SalesPeriodRange {
        if let shown = board.summary?.range, shown.period == period {
            return shown
        }
        return try await store.salesPeriodRange(period, now: Date())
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
