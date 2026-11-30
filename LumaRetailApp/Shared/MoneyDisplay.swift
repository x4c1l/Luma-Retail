import Foundation
import LumaDomain

/// Formats domain money values for Indonesian display: whole rupiah with dot
/// thousands separators, for example Rp10.000.
enum MoneyDisplay {
    static func rupiah(_ money: Money) -> String {
        "Rp" + grouped(Int(money.rupiah))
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
