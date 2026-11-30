import Foundation

/// A stock quantity in signed 64-bit thousandths of the base unit.
///
/// Thousandths keep fractional base units (0,5 kg) exact without floating
/// point (Technical Requirements §3).
public struct Quantity: Equatable, Comparable, Hashable, Sendable {
    /// Value in thousandths, for example 1500 for 1,5.
    public let thousandths: Int64

    public init(thousandths: Int64) {
        self.thousandths = thousandths
    }

    public static let zero = Quantity(thousandths: 0)
    public static let one = Quantity(thousandths: 1_000)

    public var isZero: Bool { thousandths == 0 }
    public var isNegative: Bool { thousandths < 0 }

    public func adding(_ other: Quantity) -> Quantity {
        Quantity(thousandths: thousandths + other.thousandths)
    }

    public func subtracting(_ other: Quantity) -> Quantity {
        Quantity(thousandths: thousandths - other.thousandths)
    }

    public static func < (lhs: Quantity, rhs: Quantity) -> Bool {
        lhs.thousandths < rhs.thousandths
    }
}

// MARK: - Parsing and display

extension Quantity {
    /// Largest magnitude accepted from input: one billion base units.
    public static let maximumMagnitude: Int64 = 1_000_000_000_000

    /// Parses an Indonesian decimal quantity: `1`, `1,5`, `0,25`, `-2`.
    ///
    /// A dot is accepted as the decimal separator because the keyboard may
    /// produce either. Thousands separators, spaces and more than three
    /// decimals are input errors.
    public static func parse(_ text: String) throws -> Quantity {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StoreError.invalidValue("Jumlah wajib diisi.")
        }

        var body = Substring(trimmed)
        let negative = body.hasPrefix("-")
        if negative {
            body = body.dropFirst()
        }
        guard !body.isEmpty else {
            throw StoreError.invalidValue("Jumlah tidak valid.")
        }

        let normalized = body.replacingOccurrences(of: ",", with: ".")
        guard normalized.filter({ $0 == "." }).count <= 1 else {
            throw StoreError.invalidValue("Jumlah tidak valid.")
        }

        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        let wholePart = parts[0]
        let fractionPart = parts.count == 2 ? parts[1] : ""
        guard wholePart.allSatisfy(\.isNumber), fractionPart.allSatisfy(\.isNumber) else {
            throw StoreError.invalidValue("Jumlah hanya boleh berisi angka.")
        }
        guard fractionPart.count <= 3 else {
            throw StoreError.invalidValue("Jumlah maksimal tiga angka desimal.")
        }
        guard !wholePart.isEmpty else {
            throw StoreError.invalidValue("Jumlah tidak valid.")
        }

        guard let whole = Int64(wholePart) else {
            throw StoreError.invalidValue("Jumlah terlalu besar.")
        }
        let paddedFraction = fractionPart.padding(toLength: 3, withPad: "0", startingAt: 0)
        let fraction = Int64(paddedFraction) ?? 0

        guard whole <= Quantity.maximumMagnitude / 1_000 else {
            throw StoreError.invalidValue("Jumlah terlalu besar.")
        }
        let magnitude = whole * 1_000 + fraction
        guard magnitude <= Quantity.maximumMagnitude else {
            throw StoreError.invalidValue("Jumlah terlalu besar.")
        }
        return Quantity(thousandths: negative ? -magnitude : magnitude)
    }

    /// Indonesian display text with up to three decimals and no trailing zeros:
    /// 1000 becomes `1`, 1500 becomes `1,5`.
    public var displayText: String {
        let negative = thousandths < 0
        let magnitude = negative ? -thousandths : thousandths
        let whole = magnitude / 1_000
        let fraction = magnitude % 1_000

        var text = String(whole)
        if fraction != 0 {
            var digits = String(format: "%03ld", fraction)
            while digits.hasSuffix("0") {
                digits.removeLast()
            }
            text += "," + digits
        }
        return negative ? "-" + text : text
    }
}
