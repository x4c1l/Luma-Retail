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
