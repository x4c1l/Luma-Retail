import Foundation

/// Why a unit conversion or a quantity rule rejected an input (CAT-03, SAL-01).
///
/// Every failure is an input error the owner can fix. Nothing is clamped and
/// nothing rounds: a quantity that cannot be represented exactly in the base
/// unit is refused, because a posted stock movement must match what was sold.
public enum UnitError: Error, Equatable, Sendable {
    /// A unit factor must be a positive number of thousandths.
    case invalidFactor
    /// `quantity × factor` overflowed 64-bit arithmetic.
    case overflow
    /// The quantity is not a whole number of the selected unit.
    case quantityNotWholeUnit
    /// The base quantity is not an exact multiple of the base increment.
    case incrementMismatch
    /// A quantity must be positive.
    case nonPositiveQuantity
    /// The base quantity cannot be expressed exactly in the selected unit.
    case nonRepresentableConversion
}

/// Unit conversion and quantity rules (Technical Requirements §3, CAT-03).
///
/// A unit factor is the number of base units in one of that unit, stored as
/// thousandths: the base unit has 1000, `1 dus = 40 bungkus` has 40000. A cart
/// line keeps its quantity in the selected unit, so the stock effect is always
/// `quantity × factor / 1000` and is computed exactly, never rounded.
public enum UnitMath {
    public static let thousandthsPerUnit: Int64 = 1_000

    /// The facts the rules need about one unit of a product.
    public struct Rule: Equatable, Sendable {
        /// Base units per unit, in thousandths: 1000 for the base unit.
        public let factorThousandths: Int64
        /// True for the product's base unit, whose factor is always 1000.
        public let isBase: Bool
        /// Smallest sellable step of the base unit, in thousandths.
        public let baseIncrementThousandths: Int64

        public init(
            factorThousandths: Int64,
            isBase: Bool,
            baseIncrementThousandths: Int64
        ) {
            self.factorThousandths = factorThousandths
            self.isBase = isBase
            self.baseIncrementThousandths = baseIncrementThousandths
        }
    }

    /// Base quantity for a quantity stated in `factorThousandths` units.
    ///
    /// `2 dus × 40000 / 1000 = 80000` thousandths, which is 80 bungkus. A
    /// remainder means the pair cannot be stored exactly, so it is an error.
    public static func baseQuantity(
        quantityThousandths: Int64,
        factorThousandths: Int64
    ) throws -> Int64 {
        guard factorThousandths > 0 else {
            throw UnitError.invalidFactor
        }
        guard quantityThousandths > 0 else {
            throw UnitError.nonPositiveQuantity
        }
        let (scaled, overflow) = quantityThousandths.multipliedReportingOverflow(
            by: factorThousandths
        )
        guard !overflow else {
            throw UnitError.overflow
        }
        guard scaled % thousandthsPerUnit == 0 else {
            throw UnitError.nonRepresentableConversion
        }
        return scaled / thousandthsPerUnit
    }

    /// Validates a quantity for one line and returns the base quantity.
    ///
    /// Two rules apply on purpose:
    ///
    /// - The base unit sells in steps of `base_increment_thousandths`, so a
    ///   product measured in kg with a 500-thousandths step sells 0,5 kg.
    /// - An alternative unit sells only whole units (`1 dus`, never `0,5 dus`),
    ///   and the resulting base quantity must still be an exact multiple of the
    ///   base increment. Fractional quantities are for the base unit only,
    ///   where a partial step is meaningful; half a box is not something a
    ///   receipt or a stock count can express.
    public static func validatedQuantity(
        _ quantityThousandths: Int64,
        rule: Rule
    ) throws -> Int64 {
        guard rule.factorThousandths > 0 else {
            throw UnitError.invalidFactor
        }
        guard quantityThousandths > 0 else {
            throw UnitError.nonPositiveQuantity
        }
        if !rule.isBase {
            guard quantityThousandths % thousandthsPerUnit == 0 else {
                throw UnitError.quantityNotWholeUnit
            }
        }
        let base = try baseQuantity(
            quantityThousandths: quantityThousandths,
            factorThousandths: rule.factorThousandths
        )
        guard rule.baseIncrementThousandths > 0,
              base % rule.baseIncrementThousandths == 0 else {
            throw UnitError.incrementMismatch
        }
        return base
    }

    /// The quantity in `factorThousandths` units for a base quantity, in
    /// thousandths of that unit.
    ///
    /// Used by the receipt: `80000` base thousandths with factor `40000` is
    /// `2` dus. Only values that were stored through ``validatedQuantity`` can
    /// be exact; anything else is refused instead of rounded.
    public static func unitQuantity(
        baseThousandths: Int64,
        factorThousandths: Int64
    ) throws -> Int64 {
        guard factorThousandths > 0 else {
            throw UnitError.invalidFactor
        }
        guard baseThousandths > 0 else {
            throw UnitError.nonPositiveQuantity
        }
        let (scaled, overflow) = baseThousandths.multipliedReportingOverflow(
            by: thousandthsPerUnit
        )
        guard !overflow else {
            throw UnitError.overflow
        }
        guard scaled % factorThousandths == 0 else {
            throw UnitError.nonRepresentableConversion
        }
        return scaled / factorThousandths
    }

    /// Indonesian equivalence text for a factor: `1 dus = 40 bungkus` uses `40`.
    ///
    /// Returns `nil` for a factor that is not a positive number of thousandths.
    public static func equivalenceText(factorThousandths: Int64) -> String? {
        guard factorThousandths > 0 else { return nil }
        var text = String(factorThousandths / thousandthsPerUnit)
        let fraction = factorThousandths % thousandthsPerUnit
        if fraction != 0 {
            var digits = String(format: "%03lld", fraction)
            while digits.hasSuffix("0") {
                digits.removeLast()
            }
            text += "," + digits
        }
        return text
    }
}
