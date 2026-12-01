import Foundation

/// The transaction discount chosen on D15 (SAL-02).
///
/// A fixed amount is whole rupiah; a percentage is stored as basis points, so
/// 11.5% is 1150 and 100% is 10000. Both are exact integers: no float ever
/// touches money.
public enum Discount: Equatable, Sendable {
    case none
    case amount(Money)
    case percent(basisPoints: Int)

    /// 100% expressed in basis points.
    public static let maximumBasisPoints = 10_000

    /// The column discriminator stored in `cart_draft` and `sale`.
    public enum Kind: String, CaseIterable, Sendable {
        case none
        case amount
        case percent
    }

    public var kind: Kind {
        switch self {
        case .none: return .none
        case .amount: return .amount
        case .percent: return .percent
        }
    }

    /// The raw stored value: rupiah for `.amount`, basis points for `.percent`,
    /// zero for `.none`.
    public var storedValue: Int64 {
        switch self {
        case .none: return 0
        case .amount(let money): return money.rupiah
        case .percent(let basisPoints): return Int64(basisPoints)
        }
    }

    /// Rebuilds the selection from its two stored columns. An unknown kind or
    /// an out-of-range value is a corrupt row, not a silent default.
    public static func stored(kind: String, value: Int64) throws -> Discount {
        // `Kind?` needs the unwrapped cases spelled out: a bare `.none` would
        // match the optional and never reach the stored column value.
        switch Kind(rawValue: kind) {
        case .some(.none):
            return .none
        case .some(.amount):
            guard value >= 0 else {
                throw PricingError.negativeDiscount
            }
            return .amount(Money(rupiah: value))
        case .some(.percent):
            guard value >= 0, value <= Int64(maximumBasisPoints) else {
                throw PricingError.percentOutOfRange
            }
            return .percent(basisPoints: Int(value))
        case .none:
            throw PricingError.invalidSelection
        }
    }
}

/// Why a discount or tax calculation could not produce a value.
public enum PricingError: Error, Equatable, Sendable {
    case invalidSelection
    /// The text is not a number the owner could have meant.
    case invalidNumber
    /// A percentage with more than two decimals cannot be stored exactly.
    case tooManyDecimals
    case negativeDiscount
    case discountAboveSubtotal
    case percentOutOfRange
    case negativeTaxBase
    case rateOutOfRange
    case overflow
}

/// One priced cart: line gross values, their discount allocation, the taxable
/// base, the tax and the amount due (Technical Requirements §3).
public struct PricedCart: Equatable, Sendable {
    /// Gross per line, in the input order.
    public let lineGross: [Money]
    /// Discount allocated per line, in the input order. Sums to `discount`.
    public let allocatedDiscount: [Money]
    /// Sum of the line gross values, before discount.
    public let subtotal: Money
    /// The transaction discount actually applied.
    public let discount: Money
    /// `subtotal - discount`.
    public let taxBase: Money
    /// Basis-point rate used for `tax`; zero means PPN is off.
    public let taxRateBasisPoints: Int
    /// PPN on the taxable base.
    public let tax: Money
    /// `taxBase + tax`.
    public let total: Money

    public init(
        lineGross: [Money],
        allocatedDiscount: [Money],
        subtotal: Money,
        discount: Money,
        taxBase: Money,
        taxRateBasisPoints: Int,
        tax: Money,
        total: Money
    ) {
        self.lineGross = lineGross
        self.allocatedDiscount = allocatedDiscount
        self.subtotal = subtotal
        self.discount = discount
        self.taxBase = taxBase
        self.taxRateBasisPoints = taxRateBasisPoints
        self.tax = tax
        self.total = total
    }
}

/// Pure discount and tax arithmetic (Technical Requirements §3, Monetary
/// calculation steps 2 to 4).
///
/// Every value is whole rupiah or exact basis points, every division rounds
/// half-up, and every step checks for overflow, so a posted sale can be
/// recomputed from the stored inputs alone.
public enum Pricing {
    /// Basis points per whole unit: 100% is 10000.
    public static let basisPointsPerUnit: Int64 = 10_000

    /// Applies `basisPoints` to `amount`, rounding half-up to whole rupiah.
    public static func percent(of amount: Money, basisPoints: Int) throws -> Money {
        guard basisPoints >= 0, basisPoints <= Discount.maximumBasisPoints else {
            throw PricingError.rateOutOfRange
        }
        guard amount.rupiah >= 0 else {
            throw PricingError.negativeDiscount
        }
        let (scaled, overflow) = amount.rupiah.multipliedReportingOverflow(
            by: Int64(basisPoints)
        )
        guard !overflow else { throw PricingError.overflow }
        let (rounded, roundedOverflow) = scaled.addingReportingOverflow(5_000)
        guard !roundedOverflow else { throw PricingError.overflow }
        return Money(rupiah: rounded / basisPointsPerUnit)
    }

    /// The rupiah amount a selection removes from `subtotal`.
    ///
    /// A fixed amount above the subtotal and a percentage above 100% are input
    /// errors, never silently clamped: the owner sees the message instead of a
    /// total they did not ask for.
    public static func discountAmount(
        _ discount: Discount,
        subtotal: Money
    ) throws -> Money {
        switch discount {
        case .none:
            return .zero
        case .amount(let money):
            guard money.rupiah >= 0 else { throw PricingError.negativeDiscount }
            guard money.rupiah <= subtotal.rupiah else {
                throw PricingError.discountAboveSubtotal
            }
            return money
        case .percent(let basisPoints):
            guard basisPoints >= 0, basisPoints <= Discount.maximumBasisPoints else {
                throw PricingError.percentOutOfRange
            }
            let amount = try percent(of: subtotal, basisPoints: basisPoints)
            guard amount.rupiah <= subtotal.rupiah else {
                throw PricingError.discountAboveSubtotal
            }
            return amount
        }
    }

    /// PPN on the taxable base, rounded half-up to whole rupiah.
    public static func tax(base: Money, rateBasisPoints: Int) throws -> Money {
        guard base.rupiah >= 0 else {
            throw PricingError.negativeTaxBase
        }
        guard rateBasisPoints >= 0, rateBasisPoints <= Discount.maximumBasisPoints else {
            throw PricingError.rateOutOfRange
        }
        return try percent(of: base, basisPoints: rateBasisPoints)
    }

    /// Splits one discount across the lines proportionally to their gross,
    /// with the largest-remainder method and the saved line order as the
    /// tie-breaker. The returned amounts sum exactly to `discount`.
    ///
    /// The share of line *i* is `discount × gross_i / subtotal` with the
    /// fractional part left over; the remaining rupiah go one each to the
    /// lines with the largest leftovers, earliest line first on a tie. A zero
    /// subtotal allocates nothing, because there is nothing to discount.
    public static func allocate(
        discount: Money,
        to lineGross: [Money]
    ) throws -> [Money] {
        guard discount.rupiah >= 0 else { throw PricingError.negativeDiscount }
        guard !lineGross.isEmpty else {
            guard discount.isZero else {
                throw PricingError.discountAboveSubtotal
            }
            return []
        }

        var subtotal: Int64 = 0
        for gross in lineGross {
            guard gross.rupiah >= 0 else {
                throw PricingError.negativeDiscount
            }
            let (sum, overflow) = subtotal.addingReportingOverflow(gross.rupiah)
            guard !overflow else { throw PricingError.overflow }
            subtotal = sum
        }
        guard discount.rupiah <= subtotal else {
            throw PricingError.discountAboveSubtotal
        }
        guard subtotal > 0 else {
            // Every line is zero, so there is nothing to allocate.
            return lineGross.map { _ in .zero }
        }
        guard !discount.isZero else {
            return lineGross.map { _ in .zero }
        }

        var shares = [Int64](repeating: 0, count: lineGross.count)
        var remainders = [Int64](repeating: 0, count: lineGross.count)
        var allocated: Int64 = 0

        for (index, gross) in lineGross.enumerated() {
            let (scaled, overflow) = discount.rupiah.multipliedReportingOverflow(
                by: gross.rupiah
            )
            guard !overflow else { throw PricingError.overflow }
            let share = scaled / subtotal
            shares[index] = share
            remainders[index] = scaled - share * subtotal
            let (sum, sumOverflow) = allocated.addingReportingOverflow(share)
            guard !sumOverflow else { throw PricingError.overflow }
            allocated = sum
        }

        // Largest remainder first; an equal remainder keeps the earlier line
        // ahead, which is exactly the stored position order.
        var remainder = discount.rupiah - allocated
        guard remainder >= 0 else { throw PricingError.overflow }
        if remainder > 0 {
            let order = lineGross.indices.sorted { left, right in
                if remainders[left] != remainders[right] {
                    return remainders[left] > remainders[right]
                }
                return left < right
            }
            for index in order {
                guard remainder > 0 else { break }
                shares[index] += 1
                remainder -= 1
            }
        }
        guard remainder == 0 else { throw PricingError.overflow }

        return shares.map { Money(rupiah: $0) }
    }

    /// Full pricing for a cart: subtotal, discount, taxable base, tax, total.
    ///
    /// PPN is always applied after the discount and never before it. A zero
    /// rate means PPN is off.
    public static func price(
        lineGross: [Money],
        discount: Discount,
        taxRateBasisPoints: Int
    ) throws -> PricedCart {
        let subtotal = try sum(lineGross)
        let discountMoney = try discountAmount(discount, subtotal: subtotal)
        let base = Money(rupiah: subtotal.rupiah - discountMoney.rupiah)
        let tax = try tax(base: base, rateBasisPoints: taxRateBasisPoints)
        let total = Money(rupiah: base.rupiah + tax.rupiah)
        return PricedCart(
            lineGross: lineGross,
            allocatedDiscount: try allocate(discount: discountMoney, to: lineGross),
            subtotal: subtotal,
            discount: discountMoney,
            taxBase: base,
            taxRateBasisPoints: taxRateBasisPoints,
            tax: tax,
            total: total
        )
    }

    /// Sum of whole-rupiah amounts, with overflow checked.
    public static func sum(_ amounts: [Money]) throws -> Money {
        var total: Int64 = 0
        for amount in amounts {
            let (sum, overflow) = total.addingReportingOverflow(amount.rupiah)
            guard !overflow else { throw PricingError.overflow }
            total = sum
        }
        return Money(rupiah: total)
    }
}
