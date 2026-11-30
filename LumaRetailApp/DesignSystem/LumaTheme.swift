import SwiftUI

/// Luma visual tokens from the UI/UX Design Brief §6.
/// Validation of actual text and background pairs happens with the Xcode
/// candidate in LR-1.3.
enum LumaTheme {
    static let ink = Color(hex: 0x17211D)
    static let paper = Color(hex: 0xFAF8F1)
    static let forest = Color(hex: 0x205440)
    static let sage = Color(hex: 0xE7EFE8)
    static let amber = Color(hex: 0xA34C12)

    static let cornerRadius: CGFloat = 14
    static let minimumHitTarget: CGFloat = 44

    /// Screen title, ~28 pt reference. Scales with Dynamic Type.
    static let screenTitle = Font.title.weight(.semibold)
    /// Key section title, ~23 pt reference.
    static let sectionTitle = Font.title2.weight(.semibold)
    /// Body copy, ~17 pt reference.
    static let body = Font.body
    /// Helper copy, ~15 pt reference.
    static let helper = Font.subheadline
}

extension Color {
    /// Creates a color from a 24-bit RGB hex value.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}
