import Foundation
import LumaDomain
import LumaStore

/// Display and parsing helpers shared by the product screens.
enum ProductFormat {
    /// Placeholder used in empty text fields.
    static let notSet = "Belum diisi"

    /// Parses a rupiah field: digits with optional dot thousands separators.
    /// A decimal comma or point after a separator is rejected because posted
    /// money is whole rupiah (Technical Requirements §3).
    static func parseRupiah(_ text: String) throws -> Int64 {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.lowercased().hasPrefix("rp") {
            body = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        guard !body.isEmpty else {
            throw StoreError.invalidValue("Harga wajib diisi.")
        }
        for separator in [",", " "] where body.contains(separator) {
            throw StoreError.invalidValue("Harga dalam rupiah bulat, tanpa desimal.")
        }
        let digits = body.replacingOccurrences(of: ".", with: "")
        guard digits.allSatisfy(\.isNumber), let value = Int64(digits) else {
            throw StoreError.invalidValue("Harga harus berupa angka rupiah.")
        }
        guard value >= 0 else {
            throw StoreError.invalidValue("Harga jual tidak boleh negatif.")
        }
        guard value <= 1_000_000_000_000 else {
            throw StoreError.invalidValue("Harga terlalu besar.")
        }
        return value
    }

    /// Field text for an existing price, without the Rp prefix so the owner can
    /// edit the digits directly.
    static func rupiahFieldText(_ money: Money?) -> String {
        guard let money else { return "" }
        return MoneyDisplay.grouped(Int(money.rupiah))
    }

    /// Optional rupiah field: empty means "not recorded".
    static func parseOptionalRupiah(_ text: String) throws -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try parseRupiah(trimmed)
    }

    /// Optional quantity field: empty means "not set".
    static func parseOptionalQuantity(_ text: String) throws -> Quantity? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try Quantity.parse(trimmed)
    }

    /// Stock text for a list row or detail header, for example `1,5 kg`.
    static func stock(_ quantity: Quantity, unit: String) -> String {
        "\(quantity.displayText) \(unit)"
    }

    /// Signed movement text: `+2`, `−1,5`.
    static func signed(_ quantity: Quantity) -> String {
        if quantity.thousandths > 0 {
            return "+" + quantity.displayText
        }
        if quantity.isNegative {
            return "−" + Quantity(thousandths: -quantity.thousandths).displayText
        }
        return quantity.displayText
    }

    static func date(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened)
                .locale(Locale(identifier: "id_ID"))
        )
    }

    /// Formats transaction time as `HH:mm` with colon separator (`10:42`) in the
    /// specified or current time zone, matching Stitch D04/D20 activity rows.
    static func hourMinute(_ date: Date, timeZoneIdentifier: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// Formats `yyyy-MM-dd` deterministically as `Kam, 03 Des 2026` matching Stitch D04 hero date.
    static func heroDayText(_ businessDate: String) -> String {
        let parts = businessDate.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return businessDate
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let components = DateComponents(year: year, month: month, day: day)
        let months = [
            "Jan", "Feb", "Mar", "Apr", "Mei", "Jun",
            "Jul", "Agu", "Sep", "Okt", "Nov", "Des"
        ]
        let weekdays = ["Min", "Sen", "Sel", "Rab", "Kam", "Jum", "Sab"]
        let dayPadded = String(format: "%02d", day)
        let baseDate = "\(dayPadded) \(months[month - 1]) \(parts[0])"
        guard let date = calendar.date(from: components) else {
            return baseDate
        }
        let weekdayIndex = calendar.component(.weekday, from: date) - 1
        guard weekdays.indices.contains(weekdayIndex) else {
            return baseDate
        }
        return "\(weekdays[weekdayIndex]), \(baseDate)"
    }

    /// Contextual outline SF Symbol for warung products in D05 alerts matching Stitch
    /// Material Symbols Outlined (`water_drop`, `inventory_2`, etc.), with `shippingbox` fallback.
    static func symbolName(forProductNamed name: String, unit: String) -> String {
        let haystack = "\(name) \(unit)".lowercased()
        if haystack.contains("minyak") || haystack.contains("air ") || haystack == "air" || haystack.contains("susu") || haystack.contains("kecap") || haystack.contains("sirup") || haystack.contains("saos") || haystack.contains("saus") || haystack.contains("botol") || haystack.contains("liter") || haystack.contains("galon") {
            return "drop"
        }
        if haystack.contains("kopi") || haystack.contains("teh") || haystack.contains("coklat") {
            return "cup.and.saucer"
        }
        if haystack.contains("gas") || haystack.contains("lpg") || haystack.contains("tabung") || haystack.contains("korek") {
            return "flame"
        }
        if haystack.contains("sabun") || haystack.contains("deterjen") || haystack.contains("shampo") || haystack.contains("sampo") || haystack.contains("cuci") {
            return "sparkles"
        }
        if haystack.contains("obat") || haystack.contains("vitamin") || haystack.contains("paracetamol") {
            return "pills"
        }
        if haystack.contains("telur") || haystack.contains("beras") || haystack.contains("gula") || haystack.contains("mie") || haystack.contains("mi ") || haystack.contains("tepung") || haystack.contains("roti") || haystack.contains("garam") {
            return "basket"
        }
        return "shippingbox"
    }

    /// One-line helper for a movement row: supplier, reason or the posted
    /// source, whichever exists.
    static func movementNote(_ movement: StockMovement) -> String? {
        if let supplier = movement.supplier, !supplier.isEmpty {
            return supplier
        }
        if let reason = movement.reason, !reason.isEmpty {
            return reason
        }
        return nil
    }
}
