import Foundation

/// Pure helpers for D12 Scan controls and confirmation copy so zoom presets
/// and cart-quantity strips are testable on Linux without UIKit or AVFoundation.
public enum ScanZoomCycle {
    private static let candidates: [Double] = [1.0, 1.5, 2.0]

    /// Presets supported by the active device up to `maxZoomFactor`.
    public static func presets(maxZoomFactor: Double) -> [Double] {
        let valid = candidates.filter { $0 <= maxZoomFactor + 0.001 }
        return valid.isEmpty ? [1.0] : valid
    }

    /// Advances to the next supported zoom preset, wrapping back to `1.0`.
    public static func nextZoom(after current: Double, maxZoomFactor: Double) -> Double {
        let list = presets(maxZoomFactor: maxZoomFactor)
        guard let index = list.firstIndex(where: { abs($0 - current) < 0.05 }) else {
            return list.first ?? 1.0
        }
        return list[(index + 1) % list.count]
    }

    public static func label(for factor: Double) -> String {
        if abs(factor - factor.rounded()) < 0.05 {
            return "\(Int(factor.rounded()))×"
        }
        return String(format: "%.1f×", factor)
    }
}

public enum ScanConfirmationCopy {
    /// Confirmation detail showing both the scanned increment and total in cart.
    public static func addedDetail(
        productName: String,
        addedQuantity: String,
        unitLabel: String,
        cartQuantity: String
    ) -> String {
        "\(productName) +\(addedQuantity) \(unitLabel) · Di keranjang: \(cartQuantity) \(unitLabel)"
    }

    /// Label for the visible cart shortcut in `.sale` mode.
    public static func openCartTitle(distinctLineCount: Int) -> String {
        distinctLineCount > 0 ? "Buka keranjang (\(distinctLineCount))" : "Buka keranjang"
    }
}
