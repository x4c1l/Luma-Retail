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

    private let store: OnboardingStore?
    private let startupError: String?
    private var didLoad = false

    init(store: OnboardingStore) {
        self.store = store
        self.startupError = nil
    }

    init(startupError: String) {
        self.store = nil
        self.startupError = startupError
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
                screen = .ready
                return
            }
            if let saved = try await store.loadOnboardingDraft() {
                draft = saved
                screen = saved.step == .initialSettings ? .initialSettings : .shopProfile
                return
            }
            draft = OnboardingDraft(step: .shopProfile)
            screen = .welcome
        } catch {
            errorMessage = Self.message(for: error)
            screen = .failed
        }
    }

    /// Welcome action: remember the first step and move on.
    func beginOnboarding() {
        draft.step = .shopProfile
        screen = .shopProfile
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
    /// Returns an error message to display, or `nil` on success.
    func finishOnboarding() async -> String? {
        guard let store else {
            return "Penyimpanan lokal tidak tersedia."
        }
        isSaving = true
        defer { isSaving = false }
        do {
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
            return nil
        } catch {
            return Self.message(for: error)
        }
    }

    /// Best-effort draft write. A failure here must not block the owner: the
    /// next transition tries again.
    func persistDraft() async {
        guard let store else { return }
        do {
            try await store.saveOnboardingDraft(draft)
        } catch {
            // Keep the current step usable; the draft is a convenience.
        }
    }

    private func scheduleDraftSave() {
        Task { await persistDraft() }
    }

    static func message(for error: Error) -> String {
        if let storeError = error as? StoreError {
            switch storeError {
            case .invalidValue(let text):
                return text
            case .shopAlreadyExists:
                return "Toko sudah tersimpan di perangkat ini."
            case .sqlite:
                break
            }
        }
        return "Penyimpanan lokal gagal. Coba lagi."
    }
}
