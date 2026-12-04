import SwiftUI

/// Luma Retail V1 — Glacier Blue visual tokens (`luma_retail_v1_glacier_blue.md`).
///
/// Uses Dynamic Type system typography (`SF Pro` with `.monospacedDigit()` on currency/counts
/// and `.monospaced` for 58 mm thermal receipts / barcode values) alongside tonal separation
/// between ice-blue `#EAF6FF` canvas and crisp `#FFFFFF` work surfaces.
enum LumaTheme {
    // MARK: - Glacier Blue Colors

    static let navyInk = Color(hex: 0x0A1F44)
    static let primary = Color(hex: 0x0D3E7C)
    static let onPrimary = Color(hex: 0xFFFFFF)
    static let glacierActive = Color(hex: 0x1579E6)
    static let onGlacierActive = Color(hex: 0x0E0E0E)
    static let glacierHighlight = Color(hex: 0x5BAFF9)
    static let onGlacierHighlight = Color(hex: 0x0A1F44)
    static let primaryContainer = Color(hex: 0xB9DEFF)
    static let onPrimaryContainer = Color(hex: 0x0A1F44)
    static let background = Color(hex: 0xEAF6FF)
    static let onBackground = Color(hex: 0x0A1F44)
    static let surface = Color(hex: 0xFFFFFF)
    static let onSurface = Color(hex: 0x0A1F44)
    static let surfaceVariant = Color(hex: 0xF2F8FD)
    static let onSurfaceVariant = Color(hex: 0x3D526B)
    static let outline = Color(hex: 0xB6D2EA)
    static let outlineVariant = Color(hex: 0xDCEBF7)

    static let warning = Color(hex: 0x92400E)
    static let onWarning = Color(hex: 0xFFFFFF)
    static let warningContainer = Color(hex: 0xFEF3C7)
    static let onWarningContainer = Color(hex: 0x78350F)

    static let error = Color(hex: 0xB91C1C)
    static let onError = Color(hex: 0xFFFFFF)
    static let errorContainer = Color(hex: 0xFEE2E2)
    static let onErrorContainer = Color(hex: 0x7F1D1D)

    static let success = Color(hex: 0x15803D)
    static let onSuccess = Color(hex: 0xFFFFFF)
    static let successContainer = Color(hex: 0xDCFCE7)
    static let onSuccessContainer = Color(hex: 0x14532D)

    // MARK: - Spacing & Shapes

    static let gutterXS: CGFloat = 4
    static let gutterSM: CGFloat = 8
    static let gutterMD: CGFloat = 16
    static let gutterLG: CGFloat = 24
    static let gutterXL: CGFloat = 32

    static let radiusSM: CGFloat = 8
    static let radiusMD: CGFloat = 12
    static let radiusLG: CGFloat = 16
    static let radiusXL: CGFloat = 20

    static let minimumHitTarget: CGFloat = 44
    static let primaryPillHeight: CGFloat = 56

    // MARK: - Typography (Dynamic Type)

    static let headlineLGBaseSize: CGFloat = 24
    static let bodyLGBaseSize: CGFloat = 16

    static let displayLG = Font.largeTitle.weight(.bold)
    static let displayLGMobile = Font.title.weight(.bold)
    static let headlineLG = Font.title2.weight(.bold)
    static let headlineMD = Font.title3.weight(.semibold)
    static let titleMD = Font.headline
    /// `Font.callout` renders at 16 pt Regular at default Dynamic Type (`Large`) and scales natively.
    static let bodyLG = Font.callout
    static let bodyMD = Font.subheadline
    static let labelLG = Font.subheadline.weight(.semibold)
    static let labelMD = Font.footnote.weight(.semibold)
    static let labelSM = Font.caption2.weight(.semibold)
    static let monoReceipt = Font.system(.caption, design: .monospaced)

    // MARK: - Legacy Aliases for Batch 2-4 Compatibility

    static let ink = navyInk
    static let paper = background
    static let forest = primary
    static let sage = surface
    static let amber = warning
    static let cornerRadius: CGFloat = radiusLG

    static let screenTitle = Font.title.weight(.bold)
    static let sectionTitle = Font.title3.weight(.semibold)
    static let body = Font.body
    static let helper = bodyMD
}

private struct ScaledSystemFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo textStyle: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

// MARK: - Reusable Glacier Blue Button & Card Styles

struct GlacierPrimaryPillButtonStyle: ButtonStyle {
    var backgroundColor: Color = LumaTheme.primary
    var foregroundColor: Color = LumaTheme.onPrimary
    var minHeight: CGFloat = LumaTheme.primaryPillHeight
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(LumaTheme.labelLG)
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 20)
            .background(
                Capsule()
                    .fill(
                        !isEnabled
                            ? backgroundColor.opacity(0.45)
                            : (configuration.isPressed ? LumaTheme.navyInk : backgroundColor)
                    )
            )
            .contentShape(Capsule())
    }
}

struct GlacierSecondaryPillButtonStyle: ButtonStyle {
    var minHeight: CGFloat = LumaTheme.primaryPillHeight
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(LumaTheme.labelLG)
            .foregroundStyle(LumaTheme.primary.opacity(isEnabled ? 1 : 0.45))
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 20)
            .background(
                Capsule()
                    .fill(configuration.isPressed ? LumaTheme.primaryContainer : LumaTheme.background)
            )
            .overlay(
                Capsule()
                    .stroke(LumaTheme.outlineVariant, lineWidth: 1)
            )
            .contentShape(Capsule())
    }
}

extension View {
    /// Applies Stitch `headline-lg` (24 pt bold at default size) with Dynamic Type scaling.
    func lumaHeadlineLG() -> some View {
        modifier(
            ScaledSystemFontModifier(
                size: LumaTheme.headlineLGBaseSize,
                weight: .bold,
                relativeTo: .title2
            )
        )
    }

    func glacierCard(
        background: Color = LumaTheme.surface,
        borderColor: Color = LumaTheme.outlineVariant,
        lineWidth: CGFloat = 1,
        radius: CGFloat = LumaTheme.radiusLG
    ) -> some View {
        self
            .background(background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(borderColor, lineWidth: lineWidth)
            )
    }
}

/// Circular 44×44 back button matching Stitch subscreen headers (D05, D08–D11).
struct GlacierCircleBackButton: View {
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(LumaTheme.navyInk)
                .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                .background(LumaTheme.surface, in: Circle())
                .overlay(
                    Circle()
                        .stroke(LumaTheme.outlineVariant, lineWidth: 1)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// `Selesai` pill pinned in a form header while a field is focused. It
/// replaces the `.keyboard` toolbar: iOS 26 renders that toolbar as a
/// floating glass pill that overlaps the fields it sits above (D03 evidence),
/// while this button stays in the app's own header, clear of the keyboard.
/// The label stays `"Selesai"` so VoiceOver and the E2E keyboard helper find
/// it the same way as the old toolbar button.
struct GlacierKeyboardDoneButton: View {
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Selesai")
                .font(LumaTheme.labelLG)
                .foregroundStyle(LumaTheme.onPrimary)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(LumaTheme.primary, in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: LumaTheme.minimumHitTarget)
        .contentShape(Rectangle())
        .accessibilityLabel("Selesai")
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Wrapping horizontal layout for pill chips (D07 unit chips, D11 reason chips).
struct GlacierFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? usedWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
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
