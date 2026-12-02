import Combine
import Foundation
import LumaStore

/// Owns the onboarding state machine and the persistence boundary.
///
/// Screens only talk to this object, which talks to `OnboardingStore`. The
/// concrete engine is never referenced by a view.
@MainActor
final class AppSession: ObservableObject {
    enum Screen: Equatable {
        case loading
        case welcome
        case shopProfile
        case initialSettings
        case ready
        case failed
    }

    @Published private(set) var screen: Screen = .loading
    @Published var draft = OnboardingDraft(step: .shopProfile)
    @Published private(set) var shop: Shop?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isSaving = false

    private let store: (any OnboardingStore & ProductStore & CartStore & SaleStore & BarcodeStore & StockStore & BackupStore)?
    private let startupError: String?
    private var didLoad = false
    /// Catalog state shared by the product screens once setup is complete.
    let catalog: ProductCatalogModel?
    /// Cart state shared by Beranda and Penjualan (LR-2.2).
    let cart: CartModel?
    /// Newest sales for the Penjualan tab (LR-2.4).
    let salesHistory: SalesHistoryModel?
    /// Stock warning shared by Beranda D04 and D05 (story 4.3).
    let stockAlerts: StockAlertModel?
    /// Barcode lookup for D12 (LR-2.5).
    let scanner: (any BarcodeStore)?
    /// PPN setting for D22 (LR-3.1).
    let shopSettings: ShopSettingsModel?
    /// Shop profile editing for D22 Toko.
    let shopProfile: ShopProfileSettingsModel?
    /// Receipt header/footer template editing for D19.
    let receiptTemplate: ReceiptTemplateSettingsModel?
    /// Shared Bluetooth printer coordinator for D23, D19, D17, and D18.
    let printerManager: PrinterManager?
    /// Backup and restore coordinator for D01, D24, and D25.
    let backupRestore: BackupRestoreModel?
    /// Optional consented phone transmission queue and revocation coordinator (ONB-03, TR §7).
    let phoneRegistration: PhoneRegistrationModel?

    init(
        store: any OnboardingStore & ProductStore & CartStore & SaleStore & BarcodeStore & StockStore & BackupStore
    ) {
        self.store = store
        self.startupError = nil
        self.catalog = ProductCatalogModel(store: store)
        self.cart = CartModel(store: store)
        self.salesHistory = SalesHistoryModel(store: store)
        self.stockAlerts = StockAlertModel(store: store)
        self.scanner = store
        self.shopSettings = ShopSettingsModel(store: store)
        let phoneReg = PhoneRegistrationModel()
        self.phoneRegistration = phoneReg
        let profile = ShopProfileSettingsModel(store: store, phoneRegistration: phoneReg)
        self.shopProfile = profile
        let template = ReceiptTemplateSettingsModel(store: store)
        self.receiptTemplate = template
        self.printerManager = PrinterManager()
        let backup = BackupRestoreModel(store: store)
        self.backupRestore = backup
        // A saved name or template must reach Beranda and settings rows, which
        // read this session's shop. Wired after the last stored property so the
        // closure may capture self.
        profile.onSaved = { [weak self] shop in self?.shop = shop }
        template.onSaved = { [weak self] shop in self?.shop = shop }
        backup.onRestored = { [weak self] restoredShop in
            await self?.refreshAfterRestore(restoredShop)
        }
    }

    init(startupError: String) {
        self.store = nil
        self.startupError = startupError
        self.catalog = nil
        self.cart = nil
        self.salesHistory = nil
        self.stockAlerts = nil
        self.scanner = nil
        self.shopSettings = nil
        self.shopProfile = nil
        self.receiptTemplate = nil
        self.printerManager = nil
        self.backupRestore = nil
        self.phoneRegistration = nil
    }

    /// Creates the session with the production store, or a failure session when
    /// the database cannot be opened. The recovery screen arrives in a later
    /// story.
    static func makeDefault() -> AppSession {
        do {
            let url = try StoreLocation.defaultDatabaseURL()
            let store = try LumaStore(databaseURL: url)
            return AppSession(store: store)
        } catch {
            return AppSession(startupError: Self.message(for: error))
        }
    }

    var storeName: String {
        shop?.name ?? draft.shopName
    }

    /// Reads the persisted state once: an existing shop wins, then a saved
    /// draft, then a fresh welcome screen.
    func load() async {
        guard !didLoad else { return }
        didLoad = true

        guard let store else {
            errorMessage = startupError ?? "Penyimpanan lokal tidak bisa dibuka."
            screen = .failed
            return
        }

        do {
            if let existing = try await store.loadShop() {
                shop = existing
                await cart?.load()
                screen = .ready
                phoneRegistration?.scheduleFlush()
                return
            }
            if let saved = try await store.loadOnboardingDraft() {
                draft = saved
                screen = saved.step == .initialSettings ? .initialSettings : .shopProfile
                phoneRegistration?.scheduleFlush()
                return
            }
            draft = OnboardingDraft(step: .shopProfile)
            screen = .welcome
            phoneRegistration?.scheduleFlush()
        } catch {
            errorMessage = Self.message(for: error)
            screen = .failed
        }
    }

    /// Triggers a non-blocking flush of any persisted phone queue items when the
    /// app returns to foreground, respecting backoff and single-flight limits.
    func handleAppDidBecomeActive() {
        phoneRegistration?.scheduleFlush()
    }

    /// Welcome action: skip onboarding if a shop already exists; otherwise open Profil toko.
    func beginOnboarding() {
        guard shop == nil else {
            screen = .ready
            return
        }
        draft.step = .shopProfile
        screen = .shopProfile
        scheduleDraftSave()
    }

    /// Returns from Profil toko back to Welcome so the owner can choose Pulihkan cadangan.
    func returnToWelcome() {
        draft.step = .shopProfile
        screen = .welcome
        scheduleDraftSave()
    }

    /// Profile step action: store the answers and continue to initial settings.
    func advanceToInitialSettings() async {
        draft.step = .initialSettings
        screen = .initialSettings
        await persistDraft()
    }

    /// Returns to the profile step from initial settings.
    func returnToShopProfile() {
        draft.step = .shopProfile
        screen = .shopProfile
        scheduleDraftSave()
    }

    /// Creates the shop, clears the draft and shows the shell.
    /// Queues consented optional phone upload asynchronously without ever delaying
    /// or blocking offline onboarding completion.
    /// Returns an error message to display, or `nil` on success.
    func finishOnboarding() async -> String? {
        guard let store else {
            return "Penyimpanan lokal tidak tersedia."
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let effectiveConsent = draft.phone != nil && draft.phoneConsent
            let shop = try Shop(
                name: draft.shopName,
                phone: draft.phone,
                timeZoneIdentifier: TimeZone.current.identifier,
                ppnEnabled: draft.ppnEnabled,
                ppnRateBasisPoints: draft.ppnRateBasisPoints ?? 0
            )
            try await store.saveShop(shop)
            try await store.clearOnboardingDraft()
            self.shop = shop
            screen = .ready
            if let phoneRegistration {
                Task {
                    await phoneRegistration.syncPreference(
                        phone: shop.phone,
                        consented: effectiveConsent
                    )
                }
            }
            return nil
        } catch {
            return Self.message(for: error)
        }
    }

    /// Best-effort draft write. A failure here must not block the owner: the
    /// next transition tries again.
    ///
    /// Only onboarding writes a draft. Once setup has completed the draft is
    /// cleared, so a later scene-phase change must not recreate it.
    func persistDraft() async {
        guard let store else { return }
        switch screen {
        case .welcome, .shopProfile, .initialSettings:
            break
        case .loading, .ready, .failed:
            return
        }
        do {
            try await store.saveOnboardingDraft(draft)
        } catch {
            // Keep the current step usable; the draft is a convenience.
        }
    }

    private func scheduleDraftSave() {
        Task { await persistDraft() }
    }

    /// Refreshes all session state after a verified `.lumabackup` restore so
    /// Beranda, Produk, Keranjang, Penjualan, and Pengaturan show the restored
    /// store immediately without carrying old printer pairing.
    private func refreshAfterRestore(_ restoredShop: Shop) async {
        shop = restoredShop
        screen = .ready
        printerManager?.clearSavedPairing()
        await phoneRegistration?.resetAfterRestore()
        await catalog?.refresh()
        await cart?.load()
        await salesHistory?.load()
        await stockAlerts?.load()
        await shopSettings?.load()
        await shopProfile?.load()
        await receiptTemplate?.load()
    }

    static func message(for error: Error) -> String {
        StoreErrorMessage.text(
            for: error,
            fallback: "Penyimpanan lokal gagal. Coba lagi."
        )
    }
}
