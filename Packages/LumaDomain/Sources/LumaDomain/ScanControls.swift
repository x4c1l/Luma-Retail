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

/// Decision for explicit manual barcode submission from either keyboard Done or the
/// submit button. Busy state is evaluated first so manual input and the visible scan
/// outcome are never cleared or overwritten while a scan is in flight.
public enum ScanManualSubmission: Equatable, Sendable {
    public static let busyMessage = "Tunggu sebentar, pemindaian masih diproses."
    public static let invalidMessage = "Kode tidak bisa dibaca. Periksa lagi, tanpa spasi."

    case busy(message: String)
    case invalid(message: String)
    case submit(code: String)

    public static func evaluate(rawCode: String, isWorking: Bool) -> ScanManualSubmission {
        if isWorking {
            return .busy(message: busyMessage)
        }
        guard let code = BarcodeText.normalize(rawCode) else {
            return .invalid(message: invalidMessage)
        }
        return .submit(code: code)
    }
}

/// Result state displayed by D12 Scan screen across `.sale`, `.lookup`, and `.capture`.
public enum ScanSessionOutcome: Equatable, Sendable {
    case idle
    case added(
        name: String,
        quantityText: String,
        unitLabel: String,
        cartQuantityText: String,
        cartLineCount: Int
    )
    case matched(productID: UUID, name: String)
    case captured(code: String)
    case unknown(code: String)
    case archived(name: String)
    case invalid(message: String)
}

/// Output of one async barcode lookup/cart action passed back to `ScanFlowController`.
public struct ScanSessionResolution: Equatable, Sendable {
    public let outcome: ScanSessionOutcome?
    public let errorMessage: String?

    public init(outcome: ScanSessionOutcome? = nil, errorMessage: String? = nil) {
        self.outcome = outcome
        self.errorMessage = errorMessage
    }
}

/// Portable main-actor scan coordinator governing camera deduplication, busy gating,
/// and manual code submission without duplicating requests or losing typed text.
@MainActor
public final class ScanFlowController {
    public private(set) var outcome: ScanSessionOutcome = .idle
    public var manualCode = ""
    public private(set) var isWorking = false
    public private(set) var waitMessage: String?
    public private(set) var errorMessage: String?
    public var onChange: (@MainActor () -> Void)?

    private let clock: @Sendable () -> TimeInterval
    private var gate: ScanDeduplicator

    public init(
        cooldown: TimeInterval = 2,
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.clock = clock
        self.gate = ScanDeduplicator(absenceWindow: cooldown)
    }

    public func handleDetection(
        _ codes: [String],
        requiresCatalogWork: Bool,
        resolver: @escaping @MainActor (String, Bool) async -> ScanSessionResolution
    ) {
        guard !isWorking else { return }
        guard let code = gate.record(codes, at: clock()) else { return }
        if requiresCatalogWork {
            isWorking = true
            onChange?()
        }
        Task {
            await resolve(
                code,
                fromCamera: true,
                requiresCatalogWork: requiresCatalogWork,
                resolver: resolver
            )
        }
    }

    public func submitManualCode(
        requiresCatalogWork: Bool,
        resolver: @MainActor (String, Bool) async -> ScanSessionResolution
    ) async {
        switch ScanManualSubmission.evaluate(rawCode: manualCode, isWorking: isWorking) {
        case .busy(let message):
            waitMessage = message
            onChange?()
            return
        case .invalid(let message):
            waitMessage = nil
            outcome = .invalid(message: message)
            onChange?()
            return
        case .submit(let code):
            waitMessage = nil
            manualCode = ""
            onChange?()
            await resolve(
                code,
                fromCamera: false,
                requiresCatalogWork: requiresCatalogWork,
                resolver: resolver
            )
        }
    }

    public func scanAgain() {
        gate.reset()
        outcome = .idle
        waitMessage = nil
        errorMessage = nil
        manualCode = ""
        onChange?()
    }

    public func finish() {
        gate.reset()
        waitMessage = nil
        onChange?()
    }

    private func resolve(
        _ code: String,
        fromCamera: Bool,
        requiresCatalogWork: Bool,
        resolver: @MainActor (String, Bool) async -> ScanSessionResolution
    ) async {
        if !fromCamera && isWorking {
            waitMessage = ScanManualSubmission.busyMessage
            onChange?()
            return
        }
        if requiresCatalogWork {
            isWorking = true
            onChange?()
        }
        defer {
            if requiresCatalogWork {
                isWorking = false
            }
            waitMessage = nil
            onChange?()
        }

        let resolution = await resolver(code, fromCamera)
        if let updatedOutcome = resolution.outcome {
            outcome = updatedOutcome
        }
        errorMessage = resolution.errorMessage
    }
}
