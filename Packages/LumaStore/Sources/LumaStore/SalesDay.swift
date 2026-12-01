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

    public init(
        businessDate: String,
        netSales: Money,
        cashTotal: Money,
        qrisTotal: Money,
        saleCount: Int,
        voids: [VoidedSale]
    ) {
        self.businessDate = businessDate
        self.netSales = netSales
        self.cashTotal = cashTotal
        self.qrisTotal = qrisTotal
        self.saleCount = saleCount
        self.voids = voids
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
}
