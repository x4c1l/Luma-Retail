import Foundation
import LumaDomain

/// Parses and formats the PPN rate entered as a percentage.
///
/// The rule lives in `LumaDomain.PercentText` so the PPN setting and the D15
/// discount field accept exactly the same numbers, covered by Linux tests. This
/// file is the thin app-facing alias.
enum PPNPercent {
    static func basisPoints(from text: String) -> Int? {
        try? PercentText.basisPoints(from: text)
    }

    static func text(fromBasisPoints basisPoints: Int) -> String {
        PercentText.text(basisPoints: basisPoints)
    }
}
