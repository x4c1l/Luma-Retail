#if DEBUG
import Foundation

/// CI screenshot hook (LR-3.2 Bagian D).
///
/// `simctl launch <udid> <bundle> -lumaScreenshot D14` opens that screen on
/// deterministic seed data in a throwaway database, so a CI run can capture a
/// frame worth comparing with the Khazana reference without any tapping.
/// Contract: `docs/v1/planning/screenshot-reference-map.md`.
///
/// The whole file is inside `#if DEBUG`: a release build has no parser, no
/// harness and no route, and a launch without the argument changes nothing.
enum ScreenshotScreen: String, CaseIterable {
    case welcome
    case onboardingShop = "onboarding-shop"
    case onboardingStep = "onboarding-step"
    case d03 = "D03"
    /// PPN ON with the tariff field focused, so the gallery records the
    /// keyboard-up layout. Same screen as `D03`, different input state.
    case d03Keyboard = "D03-keyboard"
    case d04 = "D04"
    case d04Empty = "D04-empty"
    case d04FirstSale = "D04-first-sale"
    case d04Healthy = "D04-healthy"
    case d05 = "D05"
    case d06 = "D06"
    case d07 = "D07"
    case d08 = "D08"
    case d09 = "D09"
    case d10 = "D10"
    case d11 = "D11"
    case d12 = "D12"
    case d14 = "D14"
    case d15 = "D15"
    case d16 = "D16"
    case d17 = "D17"
    case d18 = "D18"
    case d19 = "D19"
    case d20 = "D20"
    case d21 = "D21"
    case d22 = "D22"
    case d23 = "D23"
    case d24 = "D24"
    case d25 = "D25"

    static let argument = "-lumaScreenshot"

    /// The requested screen, or `nil` when the argument is absent or unknown.
    ///
    /// An unknown code is ignored on purpose: a typo must show the normal app,
    /// never a half-built screenshot route.
    static func requested(
        _ arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> ScreenshotScreen? {
        guard let flag = arguments.firstIndex(of: argument) else { return nil }
        let valueIndex = arguments.index(after: flag)
        guard valueIndex < arguments.endIndex else { return nil }
        return ScreenshotScreen(rawValue: arguments[valueIndex])
    }
}
#endif
