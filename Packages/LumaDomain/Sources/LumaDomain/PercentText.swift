import Foundation

/// Percentage text as an Indonesian owner types it, stored as basis points.
///
/// One parser for the PPN setting and the transaction discount, so both accept
/// exactly the same numbers: `10`, `11,5`, `0,05`. Any other shape is an input
/// error, never a silent zero. Posted money stays whole rupiah, so three
/// decimals of a percent cannot be represented and is refused.
public enum PercentText {
    /// Parses `0` to `100` with up to two decimals into basis points:
    /// `10` is 1000, `11,5` is 1150, `100,00` is 10000.
    public static func basisPoints(from text: String) throws -> Int {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasSuffix("%") {
            body = String(body.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        guard !body.isEmpty else {
            throw PricingError.invalidNumber
        }

        let normalized = body.replacingOccurrences(of: ",", with: ".")
        guard normalized.filter({ $0 == "." }).count <= 1 else {
            throw PricingError.invalidNumber
        }
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        let wholePart = String(parts[0])
        let fractionPart = parts.count == 2 ? String(parts[1]) : ""

        guard wholePart.allSatisfy(\.isNumber), fractionPart.allSatisfy(\.isNumber) else {
            throw PricingError.invalidNumber
        }
        guard !wholePart.isEmpty || !fractionPart.isEmpty else {
            throw PricingError.invalidNumber
        }
        guard fractionPart.count <= 2 else {
            throw PricingError.tooManyDecimals
        }

        // A number too long for Int64 is not a percentage the owner meant;
        // `?? 0` would turn it into a valid zero and price the sale wrong.
        guard let whole = Int64(wholePart.isEmpty ? "0" : wholePart) else {
            throw PricingError.invalidNumber
        }
        guard whole <= 100 else {
            throw PricingError.percentOutOfRange
        }
        let paddedFraction = fractionPart.padding(toLength: 2, withPad: "0", startingAt: 0)
        let fraction = fractionPart.isEmpty ? 0 : (Int(paddedFraction) ?? 0)

        let basisPoints = Int(whole) * 100 + fraction
        guard (0...Discount.maximumBasisPoints).contains(basisPoints) else {
            throw PricingError.percentOutOfRange
        }
        return basisPoints
    }

    /// Field text for a stored rate: `11`, `11,5`, `11,05`.
    public static func text(basisPoints: Int) -> String {
        let whole = basisPoints / 100
        let fraction = basisPoints % 100
        if fraction == 0 {
            return "\(whole)"
        }
        if fraction % 10 == 0 {
            return "\(whole),\(fraction / 10)"
        }
        return "\(whole),\(String(format: "%02d", fraction))"
    }
}
