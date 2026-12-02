import Foundation

/// What the Penjualan screen (D20) is showing, bound to the intent it was read
/// for.
///
/// The screen has two intents: the selected D21 period and the applied search
/// query. A read is started with a ticket, and its result is published only
/// while that ticket is still the newest one for the current intent. Everything
/// else is dropped, so a slow or failed read can never put period A's money
/// under period B's title, and a cancelled search can never fill the list.
///
/// The board also keeps the two halves apart. `summary` belongs to the period,
/// so typing a query clears `activity` and leaves the totals alone: a search
/// never changes or empties a valid period total.
///
/// This is a plain value type with no I/O, so the slow, failed and rapid-switch
/// cases are covered by Linux tests instead of only by reading the code.
public struct SalesPeriodBoard: Equatable, Sendable {
    /// The window the titles and totals describe.
    public private(set) var period: SalesPeriod
    /// The query the shown rows were asked for, trimmed by the caller.
    public private(set) var query: String
    /// Totals for `period`, or `nil` while loading and after a failure.
    public private(set) var summary: SalesPeriodSummary?
    /// Rows for `period` and `query`, or `nil`-equivalent empty while loading
    /// and after a failure.
    public private(set) var activity: [SalesActivityDay]
    public private(set) var summaryError: String?
    public private(set) var activityError: String?
    public private(set) var isLoadingSummary: Bool
    public private(set) var isLoadingActivity: Bool
    /// True when the shown rows are not the answer for the current query yet,
    /// so the view's debounced task has work to do and an unchanged text does
    /// not read twice.
    public private(set) var needsActivityRead: Bool

    private var summaryGeneration: Int
    private var activityGeneration: Int

    public init(period: SalesPeriod = .today) {
        self.period = period
        self.query = ""
        self.summary = nil
        self.activity = []
        self.summaryError = nil
        self.activityError = nil
        self.isLoadingSummary = true
        self.isLoadingActivity = true
        self.needsActivityRead = true
        self.summaryGeneration = 0
        self.activityGeneration = 0
    }

    // MARK: - Intent changes

    /// Switches the window. Every shown figure belonged to the old window, so it
    /// leaves the screen before the new read starts: with a slow or failed read
    /// the card shows its loading or error state, never the previous period's
    /// money.
    ///
    /// Returns false when the window did not change, so a repeated choice is not
    /// a new read.
    @discardableResult
    public mutating func select(period newPeriod: SalesPeriod) -> Bool {
        guard newPeriod != period else { return false }
        period = newPeriod
        summary = nil
        activity = []
        summaryError = nil
        activityError = nil
        summaryGeneration += 1
        activityGeneration += 1
        isLoadingSummary = true
        isLoadingActivity = true
        needsActivityRead = true
        return true
    }

    /// Applies a typed query. This is the list's intent only: the totals are not
    /// touched, and the rows shown before are dropped because they answered a
    /// different question.
    @discardableResult
    public mutating func search(_ newQuery: String) -> Bool {
        guard newQuery != query else { return false }
        query = newQuery
        activity = []
        activityError = nil
        activityGeneration += 1
        isLoadingActivity = true
        needsActivityRead = true
        return true
    }

    // MARK: - Reads

    /// A tickets proves which intent a result was asked for. Only the board
    /// hands them out, so a caller cannot fabricate a current one.
    public struct SummaryTicket: Equatable, Sendable {
        public let period: SalesPeriod
        fileprivate let generation: Int
    }

    public struct ActivityTicket: Equatable, Sendable {
        public let period: SalesPeriod
        public let query: String
        fileprivate let generation: Int
    }

    public mutating func beginSummaryRead() -> SummaryTicket {
        summaryGeneration += 1
        isLoadingSummary = true
        return SummaryTicket(period: period, generation: summaryGeneration)
    }

    /// Publishes the totals when the ticket is still the current one for the
    /// period on screen. Returns whether the board took the result.
    @discardableResult
    public mutating func finishSummaryRead(
        _ ticket: SummaryTicket,
        with newSummary: SalesPeriodSummary
    ) -> Bool {
        guard isCurrent(ticket) else { return false }
        summary = newSummary
        summaryError = nil
        isLoadingSummary = false
        return true
    }

    /// A failed read clears the totals of its own period instead of leaving
    /// older money on screen, and shows the retry message in their place.
    @discardableResult
    public mutating func failSummaryRead(
        _ ticket: SummaryTicket,
        message: String
    ) -> Bool {
        guard isCurrent(ticket) else { return false }
        summary = nil
        summaryError = message
        isLoadingSummary = false
        return true
    }

    public mutating func beginActivityRead() -> ActivityTicket {
        activityGeneration += 1
        isLoadingActivity = true
        needsActivityRead = false
        return ActivityTicket(
            period: period,
            query: query,
            generation: activityGeneration
        )
    }

    @discardableResult
    public mutating func finishActivityRead(
        _ ticket: ActivityTicket,
        with rows: [SalesActivityDay]
    ) -> Bool {
        guard isCurrent(ticket) else { return false }
        activity = rows
        activityError = nil
        isLoadingActivity = false
        return true
    }

    @discardableResult
    public mutating func failActivityRead(
        _ ticket: ActivityTicket,
        message: String
    ) -> Bool {
        guard isCurrent(ticket) else { return false }
        activity = []
        activityError = message
        isLoadingActivity = false
        return true
    }

    // MARK: - Checks

    private func isCurrent(_ ticket: SummaryTicket) -> Bool {
        ticket.generation == summaryGeneration && ticket.period == period
    }

    private func isCurrent(_ ticket: ActivityTicket) -> Bool {
        ticket.generation == activityGeneration
            && ticket.period == period
            && ticket.query == query
    }
}
