import Foundation
import LumaDomain

/// Field rules for the catalog, shared by the repository, the UI and the tests.
public enum ProductValidator {
    public static let maximumNameLength = 80
    public static let maximumCategoryLength = 40
    public static let maximumUnitLabelLength = 20
    public static let maximumBarcodeLength = 64

    public static func normalizedName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StoreError.invalidValue("Nama produk wajib diisi.")
        }
        guard trimmed.count <= maximumNameLength else {
            throw StoreError.invalidValue("Nama produk maksimal \(maximumNameLength) karakter.")
        }
        return trimmed
    }

    /// Lowercase, single-spaced text used for `LIKE` matching.
    public static func searchKey(for name: String) -> String {
        name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    public static func normalizedCategory(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count <= maximumCategoryLength else {
            throw StoreError.invalidValue("Kategori maksimal \(maximumCategoryLength) karakter.")
        }
        return trimmed
    }

    public static func normalizedUnitLabel(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StoreError.invalidValue("Nama satuan wajib diisi.")
        }
        guard trimmed.count <= maximumUnitLabelLength else {
            throw StoreError.invalidValue("Satuan maksimal \(maximumUnitLabelLength) karakter.")
        }
        return trimmed
    }

    public static func validatedIncrement(_ quantity: Quantity) throws -> Quantity {
        guard quantity.thousandths > 0 else {
            throw StoreError.invalidValue("Increment satuan harus lebih dari nol.")
        }
        guard quantity.thousandths <= Quantity.one.thousandths * 1_000 else {
            throw StoreError.invalidValue("Increment satuan terlalu besar.")
        }
        return quantity
    }

    public static func validatedPrice(_ rupiah: Int64) throws -> Money {
        guard rupiah >= 0 else {
            throw StoreError.invalidValue("Harga jual tidak boleh negatif.")
        }
        return Money(rupiah: rupiah)
    }

    public static func validatedCost(_ rupiah: Int64?) throws -> Money? {
        guard let rupiah else { return nil }
        guard rupiah >= 0 else {
            throw StoreError.invalidValue("Biaya tidak boleh negatif.")
        }
        return Money(rupiah: rupiah)
    }

    /// Barcodes stay text so leading zeros survive. Surrounding whitespace is
    /// trimmed; inner whitespace is rejected because a scanner never emits it.
    public static func normalizedBarcode(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count <= maximumBarcodeLength else {
            throw StoreError.invalidValue("Barcode maksimal \(maximumBarcodeLength) karakter.")
        }
        guard !trimmed.contains(where: \.isWhitespace) else {
            throw StoreError.invalidValue("Barcode tidak boleh mengandung spasi.")
        }
        return trimmed
    }

    /// Values for a new or edited alternative unit (D09).
    public static func normalizedUnit(_ draft: UnitDraft) throws -> NormalizedUnit {
        let label = try normalizedUnitLabel(draft.label)
        let factor = draft.factor.thousandths
        guard factor > 0 else {
            throw StoreError.invalidValue("Faktor satuan harus lebih dari nol.")
        }
        guard factor != 1_000 else {
            throw StoreError.invalidValue(
                "Faktor 1 sama dengan satuan dasar. Isi jumlah satuan dasar per satu satuan ini."
            )
        }
        guard factor <= Quantity.maximumMagnitude else {
            throw StoreError.invalidValue("Faktor satuan terlalu besar.")
        }
        if let price = draft.sellingPriceRupiah, price < 0 {
            throw StoreError.invalidValue("Harga satuan tidak boleh negatif.")
        }
        return NormalizedUnit(
            id: draft.id ?? UUID(),
            label: label,
            factor: Quantity(thousandths: factor),
            sellingPriceRupiah: draft.sellingPriceRupiah,
            barcode: try normalizedBarcode(draft.barcode)
        )
    }

    /// Opening balance is optional; a zero quantity with no cost stores no
    /// movement.
    public static func validatedOpening(
        quantity: Quantity?,
        cost: Int64?
    ) throws -> (quantity: Quantity, cost: Money?)? {
        let validatedCost = try validatedCost(cost)
        guard let quantity else {
            guard validatedCost == nil else {
                throw StoreError.invalidValue("Isi saldo awal sebelum mengisi biaya awal.")
            }
            return nil
        }
        guard quantity.thousandths >= 0 else {
            throw StoreError.invalidValue("Saldo awal tidak boleh negatif.")
        }
        if quantity.isZero && validatedCost == nil {
            return nil
        }
        return (quantity, validatedCost)
    }
}

// MARK: - Stock notes

extension ProductValidator {
    public static let maximumSupplierLength = 60
    public static let maximumReasonLength = 160
    public static let maximumReferenceLength = 80

    /// Optional supplier name: trimmed, empty means "not recorded".
    public static func normalizedSupplier(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count <= maximumSupplierLength else {
            throw StoreError.invalidValue(
                "Nama supplier maksimal \(maximumSupplierLength) karakter."
            )
        }
        return trimmed
    }

    /// Required reason for a count correction (D11).
    public static func normalizedReason(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw StoreError.invalidValue("Alasan koreksi wajib diisi.")
        }
        guard trimmed.count <= maximumReasonLength else {
            throw StoreError.invalidValue(
                "Alasan maksimal \(maximumReasonLength) karakter."
            )
        }
        return trimmed
    }

    /// Optional free reference, for example a delivery note number.
    public static func normalizedReference(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count <= maximumReferenceLength else {
            throw StoreError.invalidValue(
                "Catatan maksimal \(maximumReferenceLength) karakter."
            )
        }
        return trimmed
    }
}
