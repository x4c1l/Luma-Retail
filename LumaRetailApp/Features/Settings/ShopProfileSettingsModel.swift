import Combine
import Foundation
import LumaStore

/// D22 Pengaturan · Toko: the store name and the optional phone number.
///
/// The field rules live in `LumaStore.ShopFieldValidator`, the same code
/// onboarding uses, so an edit here can never save a profile onboarding would
/// reject. Committed sales keep the shop name they were written with, so
/// renaming the store never rewrites an old receipt.
///
/// The phone number stays on this device: V1 has no backend submission, so
/// this screen states that instead of showing a consent toggle that could not
/// be stored (consent is an onboarding-draft field, not a shop field).
@MainActor
final class ShopProfileSettingsModel: ObservableObject {
    @Published var nameText = ""
    @Published var phoneText = ""
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?
    /// Shown after a successful save, so the owner knows it took effect.
    @Published private(set) var confirmationMessage: String?
    /// True once a load attempt finished, so the screen can tell "still
    /// reading" apart from "there is nothing to edit".
    @Published private(set) var hasFinishedLoad = false

    private let store: any OnboardingStore
    private var shop: Shop?
    /// Runs after a successful save so the session can refresh the name shown
    /// by Beranda and the settings row.
    var onSaved: ((Shop) -> Void)?

    init(store: any OnboardingStore) {
        self.store = store
    }

    /// True once the persisted shop has been read.
    var isLoaded: Bool { shop != nil }

    /// True when the fields differ from the persisted shop.
    var hasChanges: Bool {
        guard let shop else { return false }
        return nameText != shop.name || phoneText != (shop.phone ?? "")
    }

    /// False while the name is blank, so Simpan stays disabled for the one
    /// rule the owner can fix without an error round trip.
    var isNameFilled: Bool {
        !nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Profil toko gagal dimuat. Coba lagi."
            )
        }
    }

    /// Persists the profile. Returns true when the shop row was written.
    func save() async -> Bool {
        guard !isSaving, let shop else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            let updated = try Shop(
                id: shop.id,
                name: nameText,
                phone: phoneText,
                currencyCode: shop.currencyCode,
                timeZoneIdentifier: shop.timeZoneIdentifier,
                ppnEnabled: shop.ppnEnabled,
                ppnRateBasisPoints: shop.ppnRateBasisPoints,
                receiptHeader: shop.receiptHeader,
                receiptFooter: shop.receiptFooter,
                createdAt: shop.createdAt,
                updatedAt: Date()
            )
            try await store.saveShop(updated)
            apply(updated)
            onSaved?(updated)
            confirmationMessage = "Profil toko tersimpan."
            errorMessage = nil
            return true
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Profil toko gagal disimpan. Coba lagi."
            )
            return false
        }
    }

    private func apply(_ shop: Shop) {
        self.shop = shop
        nameText = shop.name
        phoneText = shop.phone ?? ""
    }
}
