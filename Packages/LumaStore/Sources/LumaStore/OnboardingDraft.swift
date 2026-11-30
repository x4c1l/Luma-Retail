import Foundation

/// Onboarding steps that are persisted so a terminated setup can resume.
///
/// The welcome screen is not a stored step: it is always the entry surface and
/// it hands over to the first collected step.
public enum OnboardingStep: String, CaseIterable, Sendable {
    case shopProfile
    case initialSettings
}

/// Draft of the onboarding answers. Saved whenever the owner leaves a step so an
/// interrupted setup resumes after relaunch (ONB-01).
public struct OnboardingDraft: Equatable, Sendable {
    public var step: OnboardingStep
    public var shopName: String
    public var phone: String?
    public var phoneConsent: Bool
    public var ppnEnabled: Bool
    /// Rate in basis points while the owner is still typing, so an unfinished
    /// field survives a relaunch. `nil` means empty or not yet valid.
    public var ppnRateBasisPoints: Int?
    public var updatedAt: Date

    public init(
        step: OnboardingStep,
        shopName: String = "",
        phone: String? = nil,
        phoneConsent: Bool = false,
        ppnEnabled: Bool = false,
        ppnRateBasisPoints: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.step = step
        self.shopName = shopName
        self.phone = phone
        self.phoneConsent = phoneConsent
        self.ppnEnabled = ppnEnabled
        self.ppnRateBasisPoints = ppnRateBasisPoints
        self.updatedAt = updatedAt
    }
}
