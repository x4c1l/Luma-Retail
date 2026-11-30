import Foundation

/// Parses and formats the PPN rate entered as a percentage. Stored as basis
/// points so 11% is 1100 and 11,5% is 1150.
enum PPNPercent {
    static func basisPoints(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        guard normalized.filter({ $0 == "." }).count <= 1 else { return nil }

        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        let wholePart = parts[0]
        let fractionPart = parts.count == 2 ? parts[1] : ""

        guard wholePart.allSatisfy(\.isNumber), fractionPart.allSatisfy(\.isNumber) else {
            return nil
        }
        guard fractionPart.count <= 2 else { return nil }

        let whole = Int(wholePart.isEmpty ? "0" : String(wholePart)) ?? 0
        guard whole <= 100 else { return nil }

        let paddedFraction = fractionPart.padding(toLength: 2, withPad: "0", startingAt: 0)
        let fraction = fractionPart.isEmpty ? 0 : (Int(paddedFraction) ?? 0)

        let basisPoints = whole * 100 + fraction
        guard (0...10_000).contains(basisPoints) else { return nil }
        return basisPoints
    }

    static func text(fromBasisPoints basisPoints: Int) -> String {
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
