import Foundation

/// Field rules shared by the store, the onboarding UI and the tests.
public enum ShopFieldValidator {
    public static let maximumNameLength = 80
    public static let maximumPhoneDigits = 15

    /// Trims the name and requires at least one character.
    public static func normalizedName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StoreError.invalidValue("Nama toko wajib diisi.")
        }
        guard trimmed.count <= maximumNameLength else {
            throw StoreError.invalidValue("Nama toko maksimal \(maximumNameLength) karakter.")
        }
        return trimmed
    }

    /// Trims the optional phone number. Accepts digits and common Indonesian
    /// separators. An empty value means no phone number.
    public static func normalizedPhone(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789 -+()")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw StoreError.invalidValue("Nomor telepon hanya boleh berisi angka dan tanda hubung.")
        }
        let plusCount = trimmed.filter { $0 == "+" }.count
        guard plusCount == 0 || (plusCount == 1 && trimmed.hasPrefix("+")) else {
            throw StoreError.invalidValue("Tanda + hanya boleh di awal nomor telepon.")
        }
        let digits = trimmed.filter(\.isNumber)
        if trimmed.hasPrefix("+"), digits.hasPrefix("0") {
            throw StoreError.invalidValue("Nomor telepon internasional tidak boleh diawali +0.")
        }
        guard (6...maximumPhoneDigits).contains(digits.count) else {
            throw StoreError.invalidValue("Nomor telepon harus 6 sampai \(maximumPhoneDigits) angka.")
        }
        return trimmed
    }

    public static func validateTimeZone(_ identifier: String) throws {
        guard TimeZone(identifier: identifier) != nil else {
            throw StoreError.invalidValue("Zona waktu toko tidak dikenal.")
        }
    }

    /// PPN rate in basis points, 0...10000 (0% to 100%).
    public static func validatePPNRate(basisPoints: Int) throws {
        guard (0...10_000).contains(basisPoints) else {
            throw StoreError.invalidValue("Tarif PPN harus antara 0 dan 100 persen.")
        }
    }
}

/// The single shop profile for one installation (Technical Requirements §2).
public struct Shop: Equatable, Sendable {
    /// V1 is IDR only.
    public static let idrCurrencyCode = "IDR"

    public var id: UUID
    public var name: String
    public var phone: String?
    public var currencyCode: String
    public var timeZoneIdentifier: String
    public var ppnEnabled: Bool
    public var ppnRateBasisPoints: Int
    public var receiptHeader: String?
    public var receiptFooter: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        phone: String? = nil,
        currencyCode: String = Shop.idrCurrencyCode,
        timeZoneIdentifier: String = TimeZone.current.identifier,
        ppnEnabled: Bool = false,
        ppnRateBasisPoints: Int = 0,
        receiptHeader: String? = nil,
        receiptFooter: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) throws {
        let normalizedName = try ShopFieldValidator.normalizedName(name)
        let normalizedPhone = try ShopFieldValidator.normalizedPhone(phone)
        guard currencyCode == Shop.idrCurrencyCode else {
            throw StoreError.invalidValue("Mata uang V1 hanya IDR.")
        }
        try ShopFieldValidator.validateTimeZone(timeZoneIdentifier)
        try ShopFieldValidator.validatePPNRate(basisPoints: ppnRateBasisPoints)

        self.id = id
        self.name = normalizedName
        self.phone = normalizedPhone
        self.currencyCode = currencyCode
        self.timeZoneIdentifier = timeZoneIdentifier
        self.ppnEnabled = ppnEnabled
        self.ppnRateBasisPoints = ppnEnabled ? ppnRateBasisPoints : 0
        self.receiptHeader = Self.trimmedOrNil(receiptHeader)
        self.receiptFooter = Self.trimmedOrNil(receiptFooter)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? TimeZone.current
    }

    public static func trimmedOrNil(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
