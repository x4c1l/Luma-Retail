import Foundation

/// Indonesian money text: whole rupiah with dot thousands separators, for
/// example `Rp10.000`.
///
/// The formatter lives in the portable package so the negative case is covered
/// by a Linux test: a receipt may carry a negative amount once voids and
/// discounts exist, and Indonesian writing puts the sign before the currency
/// symbol (`-Rp1.000`), not after it.
public enum MoneyText {
    /// Digits only, with dot thousands separators and a leading minus when the
    /// value is negative, for example `-1.000`.
    public static func grouped(_ value: Int) -> String {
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

    /// Rupiah text for a domain money value, for example `-Rp1.000`.
    public static func rupiah(_ money: Money) -> String {
        let text = grouped(Int(money.rupiah))
        guard text.hasPrefix("-") else { return "Rp" + text }
        return "-Rp" + text.dropFirst()
    }
}
