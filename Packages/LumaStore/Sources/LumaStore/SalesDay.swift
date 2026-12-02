import Foundation
import LumaDomain

/// One full void posted on a business day, with the sale it reversed.
///
/// A void the morning after a sale belongs to the morning it happened, not to
/// the sale's own day. The original reference and date travel with the entry so
/// the detail can still trace both events (SAL-06, PRD "void on a later day").
public struct VoidedSale: Equatable, Sendable, Identifiable {
    /// The `sale_void` audit row.
    public var id: UUID
    public var saleID: UUID
    /// Reference of the original sale, for example `LR-20261201-0003`.
    public var reference: String
    /// Business date of the original sale, `yyyy-MM-dd`.
    public var saleBusinessDate: String
    /// How the original sale was paid; `nil` for a zero-total sale.
    public var method: PaymentMethod?
    /// Original item revenue after discount, before PPN.
    public var netAmount: Money
    /// Original recorded payment, including PPN.
    public var total: Money
    /// Why the owner cancelled it. Trimmed, never empty.
    public var reason: String
    /// When the void was recorded.
    public var voidedAt: Date

    public init(
        id: UUID,
        saleID: UUID,
        reference: String,
        saleBusinessDate: String,
        method: PaymentMethod?,
        netAmount: Money,
        total: Money,
        reason: String,
        voidedAt: Date
    ) {
        self.id = id
        self.saleID = saleID
        self.reference = reference
        self.saleBusinessDate = saleBusinessDate
        self.method = method
        self.netAmount = netAmount
        self.total = total
        self.reason = reason
        self.voidedAt = voidedAt
    }
}

/// One business day as Beranda (D04) and Penjualan (D20) read it (RPT-01).
///
/// `netSales` is item revenue after discount and before PPN. `cashTotal` and
/// `qrisTotal` are the recorded payments, which include PPN, so together they
/// can exceed `netSales` by the tax recorded that day. A zero-total sale has no
/// method and is counted only in `saleCount` (PRD "zero total").
///
/// Voids posted on the day reverse the original amounts in these numbers, while
/// the day the sale was paid keeps its own record. Each reversal is kept in
/// `voids` so the screen can show the impact separately and name the original
/// transaction.
public struct SalesDay: Equatable, Sendable {
    /// Store-local business date, `yyyy-MM-dd`.
    public var businessDate: String
    /// Item revenue after discount, before PPN, with the day's voids applied.
    public var netSales: Money
    /// Recorded **Tunai** payments, including PPN, with the day's voids applied.
    public var cashTotal: Money
    /// Recorded **QRIS** payments, including PPN, with the day's voids applied.
    public var qrisTotal: Money
    /// Completed transactions recorded on the day, voided later or not.
    public var saleCount: Int
    /// Voids posted on the day, newest first.
    public var voids: [VoidedSale]
    /// Estimated gross profit for the same day (RPT-02), with its cost coverage.
    public var grossProfit: GrossProfit

    public init(
        businessDate: String,
        netSales: Money,
        cashTotal: Money,
        qrisTotal: Money,
        saleCount: Int,
        voids: [VoidedSale],
        grossProfit: GrossProfit = .unknown
    ) {
        self.businessDate = businessDate
        self.netSales = netSales
        self.cashTotal = cashTotal
        self.qrisTotal = qrisTotal
        self.saleCount = saleCount
        self.voids = voids
        self.grossProfit = grossProfit
    }

    /// Both recorded payment totals, tax included.
    public var recordedTotal: Money {
        cashTotal.adding(qrisTotal)
    }

    public var voidCount: Int { voids.count }

    /// What the day's voids took back, including any PPN they reversed.
    public var voidedTotal: Money {
        var total = Money.zero
        for voided in voids {
            total = total.adding(voided.total)
        }
        return total
    }

    /// True when nothing was sold and nothing was cancelled that day.
    public var isQuiet: Bool {
        saleCount == 0 && voids.isEmpty
    }

    /// True when the day only holds cancellations: nothing was recorded, but
    /// something was reversed. "Hari ini" uses the same rule as a longer window,
    /// so D20 shows one void-only notice in every period.
    public var isVoidOnly: Bool {
        saleCount == 0 && !voids.isEmpty
    }
}

/// The window Penjualan (D20) shows, chosen on D21.
///
/// A week starts on Monday and every boundary uses the shop's own time zone
/// (story 4.1). `all` covers every recorded business date, including voids.
public enum SalesPeriod: String, CaseIterable, Equatable, Sendable, Identifiable {
    case today
    case week
    case month
    case all

    public var id: String { rawValue }

    /// Indonesian label used by D21 and the period control.
    public var displayName: String {
        switch self {
        case .today: return "Hari ini"
        case .week: return "Minggu ini"
        case .month: return "Bulan ini"
        case .all: return "Semua waktu"
        }
    }

    /// Card title for the selected window.
    public var cardTitle: String {
        switch self {
        case .today: return "Penjualan hari ini"
        case .week: return "Penjualan minggu ini"
        case .month: return "Penjualan bulan ini"
        case .all: return "Semua penjualan"
        }
    }

    /// Heading above the window's cancellation lines.
    public var cancellationTitle: String {
        switch self {
        case .today: return "Dibatalkan hari ini"
        case .week: return "Dibatalkan minggu ini"
        case .month: return "Dibatalkan bulan ini"
        case .all: return "Dibatalkan"
        }
    }
}

/// An inclusive window of business dates, `yyyy-MM-dd` in the shop's time zone.
public struct SalesPeriodRange: Equatable, Sendable {
    public var period: SalesPeriod
    public var startDate: String
    public var endDate: String

    public init(period: SalesPeriod, startDate: String, endDate: String) {
        self.period = period
        self.startDate = startDate
        self.endDate = endDate
    }

    /// True when `businessDate` falls inside the window. Both sides are
    /// zero-padded `yyyy-MM-dd` keys, so text order is date order.
    public func contains(_ businessDate: String) -> Bool {
        businessDate >= startDate && businessDate <= endDate
    }
}

/// Recorded sales plus the voids posted inside one window (RPT-01).
///
/// The figures use exactly the same rules as `SalesDay`: net item revenue is
/// after discount and before PPN, Tunai and QRIS are the recorded payments
/// including PPN, and a void reverses the original amounts on the date it was
/// posted. `recordedCount` counts every sale recorded in the window, including
/// sales that were cancelled later, which is why the screen labels it
/// "Transaksi tercatat".
public struct SalesPeriodSummary: Equatable, Sendable {
    public var range: SalesPeriodRange
    public var netSales: Money
    public var cashTotal: Money
    public var qrisTotal: Money
    public var recordedCount: Int
    /// Voids posted inside the window, newest first.
    public var voids: [VoidedSale]
    /// Estimated gross profit for the same window (RPT-02), with its coverage.
    public var grossProfit: GrossProfit

    public init(
        range: SalesPeriodRange,
        netSales: Money,
        cashTotal: Money,
        qrisTotal: Money,
        recordedCount: Int,
        voids: [VoidedSale],
        grossProfit: GrossProfit = .unknown
    ) {
        self.range = range
        self.netSales = netSales
        self.cashTotal = cashTotal
        self.qrisTotal = qrisTotal
        self.recordedCount = recordedCount
        self.voids = voids
        self.grossProfit = grossProfit
    }

    public var recordedTotal: Money {
        cashTotal.adding(qrisTotal)
    }

    public var voidCount: Int { voids.count }

    /// What the window's voids took back, including any PPN they reversed.
    public var voidedTotal: Money {
        var total = Money.zero
        for voided in voids {
            total = total.adding(voided.total)
        }
        return total
    }

    /// True when nothing was sold and nothing was cancelled in the window.
    public var isQuiet: Bool {
        recordedCount == 0 && voids.isEmpty
    }

    /// True when the window only holds cancellations: no sale was recorded, but
    /// at least one was reversed. The rule is the day's, so a one-day window and
    /// a longer one cannot disagree about being void-only.
    public var isVoidOnly: Bool {
        cardDay.isVoidOnly
    }

    /// The same shape the card renders on Beranda, so one component shows a
    /// day and a window without two sets of money rules.
    public var cardDay: SalesDay {
        SalesDay(
            businessDate: range.endDate,
            netSales: netSales,
            cashTotal: cashTotal,
            qrisTotal: qrisTotal,
            saleCount: recordedCount,
            voids: voids,
            grossProfit: grossProfit
        )
    }
}

/// One business date of D20 activity: the sales recorded that date and the
/// voids posted that date. A next-morning void therefore sits on the
/// cancellation date while the original sale stays under its own date.
public struct SalesActivityDay: Equatable, Sendable, Identifiable {
    public var businessDate: String
    public var sales: [SaleSummary]
    public var voids: [VoidedSale]

    public init(businessDate: String, sales: [SaleSummary], voids: [VoidedSale]) {
        self.businessDate = businessDate
        self.sales = sales
        self.voids = voids
    }

    public var id: String { businessDate }

    public var isEmpty: Bool { sales.isEmpty && voids.isEmpty }
}
