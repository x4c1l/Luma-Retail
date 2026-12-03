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

    /// Compact rupiah text for small dashboard stat boxes (`Rp192rb`, `Rp92,5rb`),
    /// falling back to full rupiah under Rp1.000 and rounding to 0,1rb/0,1jt/0,1m
    /// with boundary carry (`999.950` -> `Rp1jt`) and trailing zero trimmed.
    public static func compactRupiah(_ money: Money) -> String {
        let raw = money.rupiah
        let sign = raw < 0 ? "-" : ""
        let absValue = raw < 0 ? -raw : raw
        if absValue < 1_000 {
            return sign + "Rp" + grouped(Int(absValue))
        }
        if absValue < 1_000_000 {
            let tenths = (absValue + 50) / 100
            if tenths < 10_000 {
                return formatCompact(sign: sign, tenths: tenths, suffix: "rb")
            }
        }
        if absValue < 1_000_000_000 {
            let tenths = (absValue + 50_000) / 100_000
            if tenths < 10_000 {
                return formatCompact(sign: sign, tenths: tenths, suffix: "jt")
            }
        }
        let tenths = (absValue + 50_000_000) / 100_000_000
        return formatCompact(sign: sign, tenths: tenths, suffix: "m")
    }

    private static func formatCompact(sign: String, tenths: Int64, suffix: String) -> String {
        let whole = tenths / 10
        let frac = tenths % 10
        if frac == 0 {
            return "\(sign)Rp\(grouped(Int(whole)))\(suffix)"
        }
        return "\(sign)Rp\(grouped(Int(whole))),\(frac)\(suffix)"
    }
}
