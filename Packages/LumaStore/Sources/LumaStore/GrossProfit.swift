import Foundation
import LumaDomain

/// Estimated gross profit for one window (RPT-02, story 4.2).
///
/// The estimate uses each line's revenue after its allocated discount and
/// before PPN, less the cost captured on that line when it was sold. A line
/// without a captured cost is left out of the amount, but its revenue still
/// counts in `SalesDay.netSales`, so "not recorded" never shrinks the turnover.
///
/// Two different answers must stay different:
/// - `amount == .zero` is a computed zero, for example revenue equal to cost;
/// - `amount == nil` with eligible lines is "Harga modal belum tercatat";
/// - `amount == nil` without eligible lines is an empty window, never a zero
///   profit.
///
/// Coverage counts distinct products by their eligible line events, including
/// the reversals a void posts. A product is complete only when every one of its
/// line events carries a cost snapshot. A product with some costed and some
/// uncosted events makes the window mixed even when its earlier lines were
/// complete, so the note "Sebagian transaksi memiliki harga modal" can say so.
public struct GrossProfit: Equatable, Sendable {
    /// Discounted line revenue minus captured line cost, for the eligible line
    /// events that carry a cost. `nil` when nothing can be estimated.
    public var amount: Money?
    /// Distinct products whose every eligible line event carries a cost.
    public var costedProductCount: Int
    /// Distinct products with at least one eligible line event.
    public var eligibleProductCount: Int
    /// True when some product has both costed and uncosted line events.
    public var hasMixedLineCoverage: Bool
    /// True when the window holds at least one eligible line event.
    public var hasEligibleLines: Bool
    /// True when the window only holds void reversals: no sale was recorded, so
    /// the coverage text says "produk dalam pembatalan" instead of "terjual".
    public var isReversalOnly: Bool

    /// Nothing recorded: no badge, no estimate, no coverage.
    public static let unknown = GrossProfit()

    public init(
        amount: Money? = nil,
        costedProductCount: Int = 0,
        eligibleProductCount: Int = 0,
        hasMixedLineCoverage: Bool = false,
        hasEligibleLines: Bool = false,
        isReversalOnly: Bool = false
    ) {
        self.amount = amount
        self.costedProductCount = costedProductCount
        self.eligibleProductCount = eligibleProductCount
        self.hasMixedLineCoverage = hasMixedLineCoverage
        self.hasEligibleLines = hasEligibleLines
        self.isReversalOnly = isReversalOnly
    }

    /// True when an amount can be shown. `Rp0` is a real answer.
    public var hasAmount: Bool { amount != nil }

    /// True when the window has sales or reversals but none of their lines has
    /// a captured cost, which is the only case that reads "Harga modal belum
    /// tercatat".
    public var hasNoRecordedCost: Bool { hasEligibleLines && amount == nil }

    /// True when every eligible product is fully costed, so the screen shows the
    /// amount alone with no coverage sentence.
    public var isFullyCovered: Bool {
        hasAmount
            && hasEligibleLines
            && costedProductCount == eligibleProductCount
            && !hasMixedLineCoverage
    }

    /// The coverage sentence for a mixed window, or `nil` when the amount is
    /// alone. The count is by product, as the Design Brief requires, and a
    /// reversal-only window names the products it cancelled.
    public var coverageText: String? {
        guard hasAmount, !isFullyCovered else { return nil }
        let noun = isReversalOnly ? "produk dalam pembatalan" : "produk terjual"
        return "Harga modal tercatat untuk \(costedProductCount) dari "
            + "\(eligibleProductCount) \(noun)."
    }

    /// The sentence under the amount: no sales, no cost at all, or a product
    /// whose own lines are partly uncosted. `nil` when the amount stands alone.
    public var noteText: String? {
        if !hasEligibleLines {
            return "Belum ada penjualan di periode ini."
        }
        if amount == nil {
            return "Harga modal belum tercatat."
        }
        if hasMixedLineCoverage {
            return "Sebagian transaksi memiliki harga modal."
        }
        return nil
    }
}
