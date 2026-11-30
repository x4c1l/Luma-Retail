import Foundation

/// One cart line as the calculation needs it: a snapshotted unit price and a
/// base quantity in thousandths.
public struct CartLineInput: Equatable, Sendable {
    /// Snapshotted selling price in whole rupiah per base unit.
    public let unitPriceRupiah: Int64
    /// Quantity in thousandths of the base unit. Must be positive.
    public let quantityThousandths: Int64

    public init(unitPriceRupiah: Int64, quantityThousandths: Int64) {
        self.unitPriceRupiah = unitPriceRupiah
        self.quantityThousandths = quantityThousandths
    }
}

/// Line gross values plus their sum.
public struct CartTotals: Equatable, Sendable {
    /// Gross per line, in the same order as the input.
    public let lineGross: [Money]
    /// Sum of `lineGross`, before discount and tax.
    public let subtotal: Money

    public init(lineGross: [Money], subtotal: Money) {
        self.lineGross = lineGross
        self.subtotal = subtotal
    }
}

/// Why a cart calculation could not produce a value.
public enum CartMathError: Error, Equatable, Sendable {
    case negativePrice
    case nonPositiveQuantity
    case overflow
}

/// Pure cart arithmetic (Technical Requirements §3, Monetary calculation).
///
/// Money stays whole rupiah and quantities stay integer thousandths, so the
/// result is exact apart from the single documented half-up rounding per line.
/// The same functions run in the repository and the UI, so both always agree.
public enum CartMath {
    public static let thousandthsPerUnit: Int64 = 1_000

    /// Unit price × quantity, rounded half-up to whole rupiah.
    public static func lineGross(_ line: CartLineInput) throws -> Money {
        try lineGross(
            unitPriceRupiah: line.unitPriceRupiah,
            quantityThousandths: line.quantityThousandths
        )
    }

    /// Unit price × quantity, rounded half-up to whole rupiah.
    ///
    /// `price × quantityThousandths` is the exact value scaled by 1000. Adding
    /// 500 before dividing by 1000 rounds half-up, which is the documented rule
    /// for posted money.
    public static func lineGross(
        unitPriceRupiah: Int64,
        quantityThousandths: Int64
    ) throws -> Money {
        guard unitPriceRupiah >= 0 else {
            throw CartMathError.negativePrice
        }
        guard quantityThousandths > 0 else {
            throw CartMathError.nonPositiveQuantity
        }

        let (scaled, scaledOverflow) = unitPriceRupiah.multipliedReportingOverflow(
            by: quantityThousandths
        )
        guard !scaledOverflow else {
            throw CartMathError.overflow
        }
        let (rounded, roundedOverflow) = scaled.addingReportingOverflow(500)
        guard !roundedOverflow else {
            throw CartMathError.overflow
        }
        return Money(rupiah: rounded / thousandthsPerUnit)
    }

    /// Gross per line plus the subtotal, which is their sum.
    public static func totals(for lines: [CartLineInput]) throws -> CartTotals {
        var gross: [Money] = []
        gross.reserveCapacity(lines.count)

        var subtotal: Int64 = 0
        for line in lines {
            let amount = try lineGross(line)
            gross.append(amount)
            let (sum, overflow) = subtotal.addingReportingOverflow(amount.rupiah)
            guard !overflow else {
                throw CartMathError.overflow
            }
            subtotal = sum
        }
        return CartTotals(lineGross: gross, subtotal: Money(rupiah: subtotal))
    }
}
