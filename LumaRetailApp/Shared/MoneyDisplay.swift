import Foundation
import LumaDomain

/// Formats domain money values for Indonesian display: whole rupiah with dot
/// thousands separators, for example Rp10.000.
enum MoneyDisplay {
    static func rupiah(_ money: Money) -> String {
        let text = grouped(Int(money.rupiah))
        if text.hasPrefix("-") {
            // Indonesian writing puts the sign before the currency symbol.
            return "-Rp" + text.dropFirst()
        }
        return "Rp" + text
    }

    static func grouped(_ value: Int) -> String {
        let sign = value < 0 ? "-" : ""
        let digits = String(value.magnitude)
        var result = ""
        for (index, character) in digits.enumerated() {
            if index > 0 && (digits.count - index) % 3 == 0 {
                result.append(".")
            }
            result.append(character)
        }
        return sign + result
    }
}
