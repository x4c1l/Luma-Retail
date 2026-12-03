import Foundation
import LumaDomain

/// Read-only sales reporting for RPT-01 (story 4.1).
///
/// Beranda (D04) and Penjualan (D20) read these functions, so one fixture
/// cannot show two different totals. Nothing here writes, and no schema
/// changes are needed: the figures come from `sale`, `payment`, `sale_line` and
/// `sale_void`.
///
/// Every window uses the shop's own day boundaries. A week starts on Monday,
/// and a void belongs to the business date it was posted on, not to the day its
/// sale was paid.
extension LumaStore {
    // MARK: - One day

    /// Everything recorded on `businessDate`, in the shop's own day boundaries.
    public func salesDay(_ businessDate: String) async throws -> SalesDay {
        guard Self.isValidBusinessDate(businessDate) else {
            throw StoreError.invalidValue("Tanggal ringkasan harus yyyy-MM-dd.")
        }

        // Sales are read as recorded, whatever happened to them later: a void
        // the next morning does not rewrite the paid day (PRD, void on a later
        // day). Net revenue is `subtotal - discount`, which is also the stored
        // tax base (SAL-03); the payment rows carry PPN.
        let recorded = try connection.prepare("""
            SELECT count(*),
                   COALESCE(SUM(s.subtotal_rupiah - s.discount_amount_rupiah), 0),
                   COALESCE(SUM(CASE WHEN p.method = 'cash' THEN p.amount_rupiah ELSE 0 END), 0),
                   COALESCE(SUM(CASE WHEN p.method = 'qris' THEN p.amount_rupiah ELSE 0 END), 0)
            FROM sale s
            JOIN payment p ON p.sale_id = s.id
            WHERE s.business_date = ?
            """)
        try recorded.bindText(businessDate, at: 1)

        var saleCount = 0
        var netSales = Money.zero
        var cashTotal = Money.zero
        var qrisTotal = Money.zero
        if try recorded.step() {
            saleCount = Int(recorded.columnInt64(0))
            netSales = Money(rupiah: recorded.columnInt64(1))
            cashTotal = Money(rupiah: recorded.columnInt64(2))
            qrisTotal = Money(rupiah: recorded.columnInt64(3))
        }

        // A void reverses the original sale's amounts on the day it was posted.
        let voids = try voidsPosted(from: businessDate, to: businessDate)
        (netSales, cashTotal, qrisTotal) = Self.applying(
            voids,
            toNet: netSales,
            cash: cashTotal,
            qris: qrisTotal
        )

        // The estimate uses the same window as the totals, so a void the next
        // morning reverses its revenue and its cost together.
        let profit = try grossProfit(
            paidFrom: businessDate,
            paidTo: businessDate,
            voidedFrom: businessDate,
            voidedTo: businessDate,
            recordedSaleCount: saleCount,
            voidCount: voids.count
        )

        return SalesDay(
            businessDate: businessDate,
            netSales: netSales,
            cashTotal: cashTotal,
            qrisTotal: qrisTotal,
            saleCount: saleCount,
            voids: voids,
            grossProfit: profit
        )
    }

    /// The same figures for today in the shop's time zone.
    ///
    /// The store owns the day boundary, so the screens never guess it and two
    /// tabs cannot disagree about which day they are showing.
    public func todaysSalesDay() async throws -> SalesDay {
        let businessDate = try todayBusinessDate()
        return try await salesDay(businessDate)
    }

    // MARK: - Period window (D21)

    /// The inclusive business-date window for `period`, computed in the shop's
    /// time zone with a Monday week start.
    ///
    /// `now` is injectable so the boundary rules can be tested around Sunday,
    /// month ends and the new year. `all` starts at the oldest recorded
    /// business date and ends today, or covers recorded rows if the device
    /// clock sits behind one.
    public func salesPeriodRange(
        _ period: SalesPeriod,
        now: Date = Date()
    ) async throws -> SalesPeriodRange {
        let shopID = try currentShopIdentifier()
        let timeZoneIdentifier = try shopTimeZoneIdentifier(shopID: shopID)
        let timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let today = Self.businessDate(for: now, timeZoneIdentifier: timeZoneIdentifier)

        switch period {
        case .today:
            return SalesPeriodRange(period: period, startDate: today, endDate: today)
        case .week, .month:
            let bounds = try Self.periodBounds(period, now: now, timeZone: timeZone)
            return SalesPeriodRange(
                period: period,
                startDate: bounds.startDate,
                endDate: bounds.endDate
            )
        case .all:
            let recorded = try recordedDateBounds()
            let start = min(recorded.start ?? today, today)
            let end = max(recorded.end ?? today, today)
            return SalesPeriodRange(period: period, startDate: start, endDate: end)
        }
    }

    /// Recorded sales and posted voids for one window (RPT-01).
    ///
    /// A single-day window delegates to `salesDay`, so Penjualan's "Hari ini"
    /// and Beranda read exactly the same numbers by construction.
    public func salesSummary(_ range: SalesPeriodRange) async throws -> SalesPeriodSummary {
        try Self.validate(range)

        if range.startDate == range.endDate {
            let day = try await salesDay(range.startDate)
            return SalesPeriodSummary(
                range: range,
                netSales: day.netSales,
                cashTotal: day.cashTotal,
                qrisTotal: day.qrisTotal,
                recordedCount: day.saleCount,
                voids: day.voids,
                grossProfit: day.grossProfit
            )
        }

        let recorded = try connection.prepare("""
            SELECT count(*),
                   COALESCE(SUM(s.subtotal_rupiah - s.discount_amount_rupiah), 0),
                   COALESCE(SUM(CASE WHEN p.method = 'cash' THEN p.amount_rupiah ELSE 0 END), 0),
                   COALESCE(SUM(CASE WHEN p.method = 'qris' THEN p.amount_rupiah ELSE 0 END), 0)
            FROM sale s
            JOIN payment p ON p.sale_id = s.id
            WHERE s.business_date BETWEEN ? AND ?
            """)
        try recorded.bindText(range.startDate, at: 1)
        try recorded.bindText(range.endDate, at: 2)

        var recordedCount = 0
        var netSales = Money.zero
        var cashTotal = Money.zero
        var qrisTotal = Money.zero
        if try recorded.step() {
            recordedCount = Int(recorded.columnInt64(0))
            netSales = Money(rupiah: recorded.columnInt64(1))
            cashTotal = Money(rupiah: recorded.columnInt64(2))
            qrisTotal = Money(rupiah: recorded.columnInt64(3))
        }

        let voids = try voidsPosted(from: range.startDate, to: range.endDate)
        (netSales, cashTotal, qrisTotal) = Self.applying(
            voids,
            toNet: netSales,
            cash: cashTotal,
            qris: qrisTotal
        )

        let profit = try grossProfit(
            paidFrom: range.startDate,
            paidTo: range.endDate,
            voidedFrom: range.startDate,
            voidedTo: range.endDate,
            recordedSaleCount: recordedCount,
            voidCount: voids.count
        )

        return SalesPeriodSummary(
            range: range,
            netSales: netSales,
            cashTotal: cashTotal,
            qrisTotal: qrisTotal,
            recordedCount: recordedCount,
            voids: voids,
            grossProfit: profit
        )
    }

    /// D20 activity grouped by business date, newest date first.
    ///
    /// `search` filters only the rows shown. It never changes the window totals,
    /// which come from `salesSummary`. A reference or the product name captured
    /// on the sale line matches, so a renamed or archived product still answers
    /// to the name it had when it was sold.
    public func salesActivity(
        _ range: SalesPeriodRange,
        matching search: String? = nil
    ) async throws -> [SalesActivityDay] {
        try Self.validate(range)

        let pattern = Self.searchPattern(search)
        var grouped: [String: (sales: [SaleSummary], voids: [VoidedSale])] = [:]

        var salesSQL = """
            SELECT s.id, s.reference, s.occurred_at_ms, s.total_rupiah,
                   p.method, s.status, s.business_date
            FROM sale s
            JOIN payment p ON p.sale_id = s.id
            WHERE s.business_date BETWEEN ? AND ?
            """
        if pattern != nil {
            salesSQL += """

                 AND (s.reference LIKE ? ESCAPE '\\' COLLATE NOCASE
                      OR EXISTS (
                          SELECT 1 FROM sale_line l
                          WHERE l.sale_id = s.id
                            AND l.product_name LIKE ? ESCAPE '\\'
                      ))
                """
        }
        salesSQL += " ORDER BY s.business_date DESC, s.occurred_at_ms DESC, s.rowid DESC"

        let salesStatement = try connection.prepare(salesSQL)
        try salesStatement.bindText(range.startDate, at: 1)
        try salesStatement.bindText(range.endDate, at: 2)
        if let pattern {
            try salesStatement.bindText(pattern, at: 3)
            try salesStatement.bindText(pattern, at: 4)
        }

        var rawRows: [(id: UUID, reference: String, occurredAt: Date, total: Money, method: PaymentMethod?, status: SaleStatus, businessDate: String)] = []
        while try salesStatement.step() {
            guard let rawID = salesStatement.columnText(0),
                  let id = UUID(uuidString: rawID),
                  let businessDate = salesStatement.columnText(6) else {
                continue
            }
            rawRows.append((
                id: id,
                reference: salesStatement.columnText(1) ?? "",
                occurredAt: Date(epochMilliseconds: salesStatement.columnInt64(2)),
                total: Money(rupiah: salesStatement.columnInt64(3)),
                method: salesStatement.columnText(4).flatMap(PaymentMethod.init(rawValue:)),
                status: SaleStatus(rawValue: salesStatement.columnText(5) ?? "") ?? .paid,
                businessDate: businessDate
            ))
        }
        let itemSummaries = try Self.readSaleItemSummaries(saleIDs: rawRows.map(\.id), connection: connection)
        for row in rawRows {
            let summary = SaleSummary(
                id: row.id,
                reference: row.reference,
                occurredAt: row.occurredAt,
                total: row.total,
                method: row.method,
                status: row.status,
                itemSummary: itemSummaries[row.id]
            )
            grouped[row.businessDate, default: ([], [])].sales.append(summary)
        }

        for entry in try voidEntries(
            from: range.startDate,
            to: range.endDate,
            matching: pattern
        ) {
            grouped[entry.postedDate, default: ([], [])].voids.append(entry.voided)
        }

        return grouped.keys.sorted(by: >).map { date in
            let day = grouped[date] ?? ([], [])
            return SalesActivityDay(businessDate: date, sales: day.sales, voids: day.voids)
        }
    }

    // MARK: - Shared read helpers

    /// The voids posted inside a window, newest first, each with the sale it
    /// reversed so the original transaction stays traceable.
    private func voidsPosted(from startDate: String, to endDate: String) throws -> [VoidedSale] {
        try voidEntries(from: startDate, to: endDate, matching: nil).map(\.voided)
    }

    /// Posted voids with the date they were posted on, which is the date D20
    /// groups them under. `matching` filters by the original sale's reference
    /// or the product name captured on its lines.
    private func voidEntries(
        from startDate: String,
        to endDate: String,
        matching pattern: String?
    ) throws -> [(postedDate: String, voided: VoidedSale)] {
        var sql = """
            SELECT v.id, v.sale_id, s.reference, s.business_date, p.method,
                   s.subtotal_rupiah - s.discount_amount_rupiah, s.total_rupiah,
                   v.reason, v.voided_at_ms, v.business_date
            FROM sale_void v
            JOIN sale s ON s.id = v.sale_id
            JOIN payment p ON p.sale_id = s.id
            WHERE v.business_date BETWEEN ? AND ?
            """
        if pattern != nil {
            sql += """

                 AND (s.reference LIKE ? ESCAPE '\\' COLLATE NOCASE
                      OR EXISTS (
                          SELECT 1 FROM sale_line l
                          WHERE l.sale_id = s.id
                            AND l.product_name LIKE ? ESCAPE '\\'
                      ))
                """
        }
        sql += " ORDER BY v.business_date DESC, v.voided_at_ms DESC, v.rowid DESC"

        let statement = try connection.prepare(sql)
        try statement.bindText(startDate, at: 1)
        try statement.bindText(endDate, at: 2)
        if let pattern {
            try statement.bindText(pattern, at: 3)
            try statement.bindText(pattern, at: 4)
        }

        var entries: [(postedDate: String, voided: VoidedSale)] = []
        while try statement.step() {
            guard let rawVoidID = statement.columnText(0),
                  let voidID = UUID(uuidString: rawVoidID),
                  let rawSaleID = statement.columnText(1),
                  let saleID = UUID(uuidString: rawSaleID),
                  let postedDate = statement.columnText(9) else {
                continue
            }
            let voided = VoidedSale(
                id: voidID,
                saleID: saleID,
                reference: statement.columnText(2) ?? "",
                saleBusinessDate: statement.columnText(3) ?? "",
                method: statement.columnText(4).flatMap(PaymentMethod.init(rawValue:)),
                netAmount: Money(rupiah: statement.columnInt64(5)),
                total: Money(rupiah: statement.columnInt64(6)),
                reason: statement.columnText(7) ?? "",
                voidedAt: Date(epochMilliseconds: statement.columnInt64(8))
            )
            entries.append((postedDate, voided))
        }
        return entries
    }

    /// Subtracts each posted void from the window's headline figures. A
    /// zero-total sale has no method and no money to reverse, so only its
    /// revenue moves.
    private static func applying(
        _ voids: [VoidedSale],
        toNet net: Money,
        cash: Money,
        qris: Money
    ) -> (Money, Money, Money) {
        var netSales = net
        var cashTotal = cash
        var qrisTotal = qris
        for voided in voids {
            netSales = netSales.subtracting(voided.netAmount)
            switch voided.method {
            case .cash:
                cashTotal = cashTotal.subtracting(voided.total)
            case .qris:
                qrisTotal = qrisTotal.subtracting(voided.total)
            case nil:
                break
            }
        }
        return (netSales, cashTotal, qrisTotal)
    }

    /// The window's estimated gross profit (RPT-02).
    ///
    /// The SQL does the grouping, because "distinct products" and "every line
    /// event of that product" cannot be answered from a single total. Each line
    /// contributes its revenue after the stored discount allocation and, when
    /// the sale captured one, its cost. Cost is recomputed from the snapshot at
    /// the same half-up rule the checkout used (`unit cost × base quantity`,
    /// rounded once per line), so a later restock or price change cannot move an
    /// old estimate.
    ///
    /// A void reverses the original line events on the date it was posted: the
    /// same rows arrive once with a negative sign, so a same-day void nets to
    /// zero while a next-morning void lands on its own day, exactly like the
    /// money totals.
    private func grossProfit(
        paidFrom: String,
        paidTo: String,
        voidedFrom: String,
        voidedTo: String,
        recordedSaleCount: Int,
        voidCount: Int
    ) throws -> GrossProfit {
        // One row per eligible line event, positive for a sale and negative for
        // a reversal. The extended cost is computed here with the same half-up
        // function checkout uses, not in SQL, so the rounding rule has one
        // implementation and an impossible value fails loudly instead of
        // turning into a float.
        let statement = try connection.prepare("""
            SELECT COALESCE(l.product_id, l.id) AS product_key,
                   l.quantity_thousandths,
                   l.unit_cost_rupiah,
                   l.line_gross_rupiah - l.allocated_discount_rupiah AS revenue,
                   1 AS direction
            FROM sale s
            JOIN sale_line l ON l.sale_id = s.id
            WHERE s.business_date BETWEEN ? AND ?
            UNION ALL
            SELECT COALESCE(l.product_id, l.id),
                   l.quantity_thousandths,
                   l.unit_cost_rupiah,
                   l.line_gross_rupiah - l.allocated_discount_rupiah,
                   -1
            FROM sale_void v
            JOIN sale_line l ON l.sale_id = v.sale_id
            WHERE v.business_date BETWEEN ? AND ?
            """)
        try statement.bindText(paidFrom, at: 1)
        try statement.bindText(paidTo, at: 2)
        try statement.bindText(voidedFrom, at: 3)
        try statement.bindText(voidedTo, at: 4)

        /// Per product: was every eligible line event costed?
        struct Tally {
            var events = 0
            var uncosted = 0
            var costed = 0
        }

        var tallies: [String: Tally] = [:]
        var amount: Int64 = 0
        var costedLineEvents = 0

        while try statement.step() {
            let key = statement.columnText(0) ?? ""
            let quantity = statement.columnInt64(1)
            let direction = statement.columnInt64(4)
            let revenue = statement.columnInt64(3) * direction

            var tally = tallies[key] ?? Tally()
            tally.events += 1

            if statement.isNull(2) {
                tally.uncosted += 1
            } else {
                tally.costed += 1
                costedLineEvents += 1

                let unitCost = statement.columnInt64(2)
                let cost: Money
                do {
                    cost = try CartMath.lineGross(
                        unitPriceRupiah: unitCost,
                        quantityThousandths: quantity
                    )
                } catch {
                    throw StoreError.invalidValue(
                        "Biaya per baris tidak bisa dihitung untuk estimasi laba kotor."
                    )
                }

                let contribution = revenue - cost.rupiah * direction
                let (next, overflow) = amount.addingReportingOverflow(contribution)
                guard !overflow else {
                    throw StoreError.invalidValue("Estimasi laba kotor melebihi batas angka.")
                }
                amount = next
            }

            tallies[key] = tally
        }

        var mixedLineCoverage = false
        var costedProducts = 0
        for tally in tallies.values {
            if tally.uncosted == 0 {
                costedProducts += 1
            } else if tally.costed > 0 && tally.uncosted < tally.events {
                // The same product sold once with a cost and once without it:
                // the window is mixed even though every product here is known.
                mixedLineCoverage = true
            }
        }

        return GrossProfit(
            amount: costedLineEvents > 0 ? Money(rupiah: amount) : nil,
            costedProductCount: costedProducts,
            eligibleProductCount: tallies.count,
            hasMixedLineCoverage: mixedLineCoverage,
            hasEligibleLines: !tallies.isEmpty,
            isReversalOnly: recordedSaleCount == 0 && voidCount > 0
        )
    }

    /// The oldest and newest recorded business date across sales and voids.
    /// `nil` when the store has no sale yet.
    private func recordedDateBounds() throws -> (start: String?, end: String?) {
        let statement = try connection.prepare("""
            SELECT MIN(d), MAX(d) FROM (
                SELECT business_date AS d FROM sale
                UNION ALL
                SELECT business_date AS d FROM sale_void
            )
            """)
        guard try statement.step() else { return (nil, nil) }
        return (statement.columnText(0), statement.columnText(1))
    }

    private func todayBusinessDate() throws -> String {
        let shopID = try currentShopIdentifier()
        let timeZoneIdentifier = try shopTimeZoneIdentifier(shopID: shopID)
        return Self.businessDate(for: Date(), timeZoneIdentifier: timeZoneIdentifier)
    }

    // MARK: - Date rules

    /// Strict `yyyy-MM-dd` check: the length, the digits and a real calendar
    /// date. `2026-13-45` and `2026-02-30` are rejected instead of reading an
    /// empty day.
    static func isValidBusinessDate(_ key: String) -> Bool {
        guard key.count == 10 else { return false }
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return false
        }

        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(secondsFromGMT: 0) else { return false }
        calendar.timeZone = utc
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return false }
        let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
        return roundTrip.year == year
            && roundTrip.month == month
            && roundTrip.day == day
    }

    static func validate(_ range: SalesPeriodRange) throws {
        guard isValidBusinessDate(range.startDate),
              isValidBusinessDate(range.endDate) else {
            throw StoreError.invalidValue("Rentang tanggal harus yyyy-MM-dd.")
        }
        guard range.startDate <= range.endDate else {
            throw StoreError.invalidValue("Tanggal awal tidak boleh setelah tanggal akhir.")
        }
    }

    /// Monday-based week and calendar-month bounds in the shop's time zone.
    static func periodBounds(
        _ period: SalesPeriod,
        now: Date,
        timeZone: TimeZone
    ) throws -> (startDate: String, endDate: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2

        let today = calendar.startOfDay(for: now)
        let start: Date
        let end: Date
        switch period {
        case .week:
            guard let interval = calendar.dateInterval(of: .weekOfYear, for: today),
                  let last = calendar.date(byAdding: .day, value: 6, to: interval.start) else {
                throw StoreError.invalidValue("Minggu tidak bisa dihitung.")
            }
            start = interval.start
            end = last
        case .month:
            guard let interval = calendar.dateInterval(of: .month, for: today),
                  let last = calendar.date(byAdding: .day, value: -1, to: interval.end) else {
                throw StoreError.invalidValue("Bulan tidak bisa dihitung.")
            }
            start = interval.start
            end = last
        case .today, .all:
            start = today
            end = today
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return (formatter.string(from: start), formatter.string(from: end))
    }

    /// `%text%` with SQL wildcards escaped, or `nil` for a blank search.
    static func searchPattern(_ search: String?) -> String? {
        let trimmed = search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        var escaped = trimmed.replacingOccurrences(of: "\\", with: "\\\\")
        escaped = escaped.replacingOccurrences(of: "%", with: "\\%")
        escaped = escaped.replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }
}
