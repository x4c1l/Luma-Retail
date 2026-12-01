import Combine
import Foundation
import LumaDomain
import LumaStore

/// D22 Pengaturan · Penjualan dan struk: the PPN toggle and its rate.
///
/// The setting belongs to the shop row, so it applies to the next transaction
/// only. Committed sales keep their own stored rate, base and amount, which is
/// why changing this screen never rewrites an old receipt.
@MainActor
final class ShopSettingsModel: ObservableObject {
    @Published var ppnEnabled = false
    @Published var rateText = ""
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?
    /// Shown after a successful save, so the owner knows it took effect.
    @Published private(set) var confirmationMessage: String?

    private let store: any OnboardingStore
    private var shop: Shop?

    init(store: any OnboardingStore) {
        self.store = store
    }

    /// True once the persisted shop has been read.
    var isLoaded: Bool { shop != nil }

    /// True when the fields differ from the persisted shop.
    var hasChanges: Bool {
        guard let shop else { return false }
        return ppnEnabled != shop.ppnEnabled || rateBasisPoints != shop.ppnRateBasisPoints
    }

    /// Parsed rate, or `nil` while the text is not a valid percentage.
    var rateBasisPoints: Int {
        if !ppnEnabled {
            return 0
        }
        return (try? PercentText.basisPoints(from: rateText)) ?? shop?.ppnRateBasisPoints ?? 0
    }

    /// True when the rate field holds usable text.
    var isRateValid: Bool {
        !ppnEnabled || (try? PercentText.basisPoints(from: rateText)) != nil
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            guard let loaded = try await store.loadShop() else {
                errorMessage = "Profil toko belum ada di perangkat ini."
                return
            }
            shop = loaded
            ppnEnabled = loaded.ppnEnabled
            rateText = loaded.ppnEnabled
                ? PercentText.text(basisPoints: loaded.ppnRateBasisPoints)
                : ""
            errorMessage = nil
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Setelan gagal dimuat. Coba lagi."
            )
        }
    }

    /// Persists the PPN setting. Returns true when the shop row was written.
    func save() async -> Bool {
        guard !isSaving, let shop else { return false }
        let basisPoints: Int
        if ppnEnabled {
            do {
                basisPoints = try PercentText.basisPoints(from: rateText)
            } catch {
                errorMessage = "Masukkan tarif PPN antara 0 dan 100, maksimal dua angka desimal."
                return false
            }
        } else {
            basisPoints = 0
        }

        isSaving = true
        defer { isSaving = false }
        do {
            let updated = try Shop(
                id: shop.id,
                name: shop.name,
                phone: shop.phone,
                currencyCode: shop.currencyCode,
                timeZoneIdentifier: shop.timeZoneIdentifier,
                ppnEnabled: ppnEnabled,
                ppnRateBasisPoints: basisPoints,
                receiptHeader: shop.receiptHeader,
                receiptFooter: shop.receiptFooter,
                createdAt: shop.createdAt,
                updatedAt: Date()
            )
            try await store.saveShop(updated)
            self.shop = updated
            confirmationMessage = ppnEnabled
                ? "PPN \(PercentText.text(basisPoints: basisPoints))% berlaku untuk penjualan berikutnya."
                : "PPN mati. Penjualan berikutnya dicatat tanpa pajak tambahan."
            errorMessage = nil
            return true
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Setelan gagal disimpan. Coba lagi."
            )
            return false
        }
    }
}
