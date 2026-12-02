import Foundation

/// The persistence surface the onboarding UI depends on.
///
/// The app is injected with this protocol so screens can be exercised with a
/// test double, and so the runtime is never coupled to a concrete storage
/// engine. `LumaStore` is the production conformance.
public protocol OnboardingStore: Sendable {
    /// Returns the single shop profile, or `nil` before setup completes.
    func loadShop() async throws -> Shop?
    /// Creates the shop, or updates the existing shop with the same id.
    /// Throws `StoreError.shopAlreadyExists` for a different id.
    func saveShop(_ shop: Shop) async throws
    /// Updates only `receiptHeader` and `receiptFooter` on the single shop row
    /// without overwriting profile, PPN, or other shop fields.
    func saveReceiptTemplate(header: String?, footer: String?) async throws -> Shop
    /// True once a shop profile exists. Setup is complete at that point.
    func hasCompletedSetup() async throws -> Bool
    /// Returns the persisted onboarding draft, or `nil` when none is stored.
    func loadOnboardingDraft() async throws -> OnboardingDraft?
    /// Stores the draft, replacing any previous one.
    func saveOnboardingDraft(_ draft: OnboardingDraft) async throws
    /// Removes the draft after a completed setup.
    func clearOnboardingDraft() async throws
}
