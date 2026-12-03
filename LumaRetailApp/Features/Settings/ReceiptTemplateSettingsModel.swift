import Combine
import Foundation
import LumaDomain
import LumaStore

/// D19 Pengaturan · Template struk: multiline receipt header and footer with
/// a live 58 mm thermal paper preview using synthetic sample data.
///
/// Saving writes only `receiptHeader` and `receiptFooter` on the single shop
/// row, so store profile and PPN settings are never overwritten. Existing
/// committed sales keep the snapshot captured at checkout; the new template
/// applies to subsequent sales only.
@MainActor
final class ReceiptTemplateSettingsModel: ObservableObject {
    @Published var headerText = ""
    @Published var footerText = ""
    @Published private(set) var shopName = "Warung Luma"
    @Published private(set) var ppnEnabled = false
    @Published private(set) var ppnRateBasisPoints = 0
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var hasFinishedLoad = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var confirmationMessage: String?

    private let store: any OnboardingStore
    private var shop: Shop?
    /// Keeps `AppSession.shop` in sync after saving.
    var onSaved: ((Shop) -> Void)?

    init(store: any OnboardingStore) {
        self.store = store
    }

    var isLoaded: Bool { shop != nil }

    var hasChanges: Bool {
        guard let shop else { return false }
        return Shop.trimmedOrNil(headerText) != shop.receiptHeader
            || Shop.trimmedOrNil(footerText) != shop.receiptFooter
    }

    var isDefault: Bool {
        Shop.trimmedOrNil(headerText) == nil && Shop.trimmedOrNil(footerText) == nil
    }

    var trimmedHeader: String? {
        Shop.trimmedOrNil(headerText)
    }

    var trimmedFooter: String? {
        Shop.trimmedOrNil(footerText)
    }

    /// Short status label shown on the Penjualan dan struk settings screen.
    var statusSummary: String {
        guard let shop else { return "Bawaan" }
        let hasCustom = shop.receiptHeader != nil || shop.receiptFooter != nil
        return hasCustom ? "Kustom" : "Bawaan"
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            hasFinishedLoad = true
        }
        do {
            guard let loaded = try await store.loadShop() else {
                errorMessage = "Profil toko belum ada di perangkat ini."
                return
            }
            apply(loaded)
            errorMessage = nil
            confirmationMessage = nil
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Template struk gagal dimuat. Coba lagi."
            )
        }
    }

    /// Clears the draft header and footer back to the default (empty) template.
    /// The owner still taps Simpan to persist, or Batal to discard.
    func resetToDefault() {
        headerText = ""
        footerText = ""
        confirmationMessage = nil
        errorMessage = nil
    }

    /// Restores the last saved header and footer without touching storage.
    func discardChanges() {
        headerText = shop?.receiptHeader ?? ""
        footerText = shop?.receiptFooter ?? ""
        confirmationMessage = nil
        errorMessage = nil
    }

    /// Persists only `receiptHeader` and `receiptFooter`. Preserves `headerText`
    /// and `footerText` on failure so the owner can retry without retyping.
    func save() async -> Bool {
        guard !isSaving, shop != nil else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            let updated = try await store.saveReceiptTemplate(
                header: headerText,
                footer: footerText
            )
            apply(updated)
            onSaved?(updated)
            confirmationMessage = "Template struk tersimpan."
            errorMessage = nil
            return true
        } catch {
            confirmationMessage = nil
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Template struk gagal disimpan. Coba lagi."
            )
            return false
        }
    }

    private func apply(_ shop: Shop) {
        self.shop = shop
        shopName = shop.name
        ppnEnabled = shop.ppnEnabled
        ppnRateBasisPoints = shop.ppnRateBasisPoints
        headerText = shop.receiptHeader ?? ""
        footerText = shop.receiptFooter ?? ""
    }

    // MARK: - Synthetic 58 mm preview fixture

    struct SampleLine: Identifiable {
        let id: Int
        let name: String
        let quantityAndPrice: String
        let lineTotal: Money
    }

    struct SampleReceipt {
        let reference: String
        let dateText: String
        let lines: [SampleLine]
        let subtotal: Money
        let discount: Money
        let ppnRateBasisPoints: Int
        let taxAmount: Money
        let total: Money
        let paymentMethod: String
    }

    var sampleReceipt: SampleReceipt {
        let lines = [
            SampleLine(
                id: 1,
                name: "Beras Pandan Wangi Cap Bunga 5 kg",
                quantityAndPrice: "1 sak × Rp72.000",
                lineTotal: Money(rupiah: 72_000)
            ),
            SampleLine(
                id: 2,
                name: "Kopi Kapal Api Special Mix Renteng",
                quantityAndPrice: "2 renteng × Rp15.500",
                lineTotal: Money(rupiah: 31_000)
            ),
            SampleLine(
                id: 3,
                name: "Minyak Goreng Kemasan 1L",
                quantityAndPrice: "1 pouch × Rp18.500",
                lineTotal: Money(rupiah: 18_500)
            )
        ]
        let subtotal = Money(rupiah: 121_500)
        let discount = Money(rupiah: 5_000)
        let taxBase = Money(rupiah: subtotal.rupiah - discount.rupiah)
        let activeBasisPoints = ppnEnabled ? ppnRateBasisPoints : 0
        let taxAmount = activeBasisPoints > 0
            ? ((try? Pricing.tax(base: taxBase, rateBasisPoints: activeBasisPoints)) ?? .zero)
            : .zero
        let total = Money(rupiah: taxBase.rupiah + taxAmount.rupiah)
        return SampleReceipt(
            reference: "LM-20261202-0007",
            dateText: "2 Des 2026, 14.30",
            lines: lines,
            subtotal: subtotal,
            discount: discount,
            ppnRateBasisPoints: activeBasisPoints,
            taxAmount: taxAmount,
            total: total,
            paymentMethod: "Tunai"
        )
    }
}
