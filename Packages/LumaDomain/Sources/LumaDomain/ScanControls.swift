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
    /// Stitch `#scan-match` title showing the matched product and added linked unit.
    public static func addedTitle(
        productName: String,
        addedQuantity: String,
        unitLabel: String
    ) -> String {
        "\(productName) (+\(addedQuantity) \(unitLabel))"
    }

    /// Stitch `#scan-match` subtitle pairing unit price with the running cart quantity.
    public static func addedSubtitle(
        unitPrice: Money,
        cartQuantity: String,
        unitLabel: String
    ) -> String {
        "\(MoneyText.rupiah(unitPrice)) · Di keranjang \(cartQuantity) \(unitLabel)"
    }

    /// Confirmation detail showing both the scanned increment and total in cart.
    public static func addedDetail(
        productName: String,
        addedQuantity: String,
        unitLabel: String,
        cartQuantity: String
    ) -> String {
        "\(productName) +\(addedQuantity) \(unitLabel) · Di keranjang: \(cartQuantity) \(unitLabel)"
    }

    /// Item badge on Stitch D12's sticky cart dock (`"2 item"`).
    public static func cartItemBadge(distinctLineCount: Int) -> String {
        "\(max(0, distinctLineCount)) item"
    }

    /// Label for the visible cart shortcut in `.sale` mode.
    public static func openCartTitle(distinctLineCount: Int) -> String {
        distinctLineCount > 0 ? "Buka keranjang (\(distinctLineCount))" : "Buka keranjang"
    }
}

/// Pure Foundation PCM RIFF/WAVE generator for the D12 POS barcode scanner beep.
///
/// Synthesizing the 16-bit mono WAV tone in memory keeps the audio 100% offline
/// without external asset files while preventing speaker clicks via short fade ramps.
public enum ScannerBeepWaveform {
    public static let defaultFrequencyHz: Double = 2_500
    public static let defaultDurationSeconds: Double = 0.08
    public static let defaultSampleRate: Int = 44_100
    public static let defaultAmplitude: Double = 0.55

    public static func makeWAVData(
        frequencyHz: Double = defaultFrequencyHz,
        durationSeconds: Double = defaultDurationSeconds,
        sampleRate: Int = defaultSampleRate,
        amplitude: Double = defaultAmplitude
    ) -> Data {
        let safeRate = max(8_000, sampleRate)
        let safeDuration = max(0.01, durationSeconds)
        let safeAmplitude = min(max(0.0, amplitude), 1.0)
        let sampleCount = max(2, Int((safeDuration * Double(safeRate)).rounded()))
        let dataBytes = sampleCount * 2
        let riffChunkSize = UInt32(36 + dataBytes)
        let byteRate = UInt32(safeRate * 2)

        var buffer = Data(capacity: 44 + dataBytes)
        buffer.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendUInt32LE(riffChunkSize, to: &buffer)
        buffer.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        buffer.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendUInt32LE(16, to: &buffer)                     // PCM fmt chunk size
        appendUInt16LE(1, to: &buffer)                      // audioFormat = 1 (PCM)
        appendUInt16LE(1, to: &buffer)                      // numChannels = 1 (mono)
        appendUInt32LE(UInt32(safeRate), to: &buffer)       // sampleRate
        appendUInt32LE(byteRate, to: &buffer)               // byteRate
        appendUInt16LE(2, to: &buffer)                      // blockAlign
        appendUInt16LE(16, to: &buffer)                     // bitsPerSample
        buffer.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendUInt32LE(UInt32(dataBytes), to: &buffer)

        let attackSamples = max(1, min(sampleCount / 4, Int(0.004 * Double(safeRate))))
        let decaySamples = max(1, min(sampleCount / 3, Int(0.010 * Double(safeRate))))
        let angular = 2.0 * Double.pi * frequencyHz / Double(safeRate)
        let peakScale = safeAmplitude * Double(Int16.max)

        for index in 0..<sampleCount {
            let envelope: Double
            if index < attackSamples {
                envelope = Double(index) / Double(attackSamples)
            } else if sampleCount - 1 - index < decaySamples {
                envelope = Double(sampleCount - 1 - index) / Double(decaySamples)
            } else {
                envelope = 1.0
            }

            let phase = angular * Double(index)
            // Fundamental + light 2nd harmonic produces a distinct retail scanner timbre.
            let rawWave = 0.88 * sin(phase) + 0.12 * sin(2.0 * phase)
            let clamped = min(max(rawWave * envelope, -1.0), 1.0)
            let pcmSample = Int16((clamped * peakScale).rounded())
            appendInt16LE(pcmSample, to: &buffer)
        }
        return buffer
    }

    private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { data.append(contentsOf: $0) }
    }

    private static func appendInt16LE(_ value: Int16, to data: inout Data) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { data.append(contentsOf: $0) }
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

/// Details of the cart addition just committed by a `.sale` scan, carried on
/// `ScanSessionOutcome.added` for Stitch `#scan-match` pricing and `Batal` undo.
public struct ScanAddedRecord: Equatable, Sendable {
    public let productID: UUID
    public let unitID: UUID
    public let addedThousandths: Int64
    public let unitPrice: Money

    public init(
        productID: UUID,
        unitID: UUID,
        addedThousandths: Int64,
        unitPrice: Money
    ) {
        self.productID = productID
        self.unitID = unitID
        self.addedThousandths = addedThousandths
        self.unitPrice = unitPrice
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
        cartLineCount: Int,
        record: ScanAddedRecord? = nil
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
    /// True strictly when a `.sale` scan committed one unit addition to the cart.
    /// Unknown, archived, invalid/error, lookup, and capture outcomes leave this `false`.
    public let triggersSuccessBeep: Bool

    public init(
        outcome: ScanSessionOutcome? = nil,
        errorMessage: String? = nil,
        triggersSuccessBeep: Bool = false
    ) {
        self.outcome = outcome
        self.errorMessage = errorMessage
        self.triggersSuccessBeep = triggersSuccessBeep
    }
}

/// One cart write for a sale read that found a sellable unit.
///
/// The read has already awaited SQLite, so the scan screen may have closed in
/// the meantime and only `ScanFlowController` knows whether the session that
/// asked is still live. The controller, not the resolver, therefore decides
/// whether `perform` runs at all, and runs it at most once.
public struct ScanCartCommit: Sendable {
    /// Performs the one linked-unit addition and returns the resolution to
    /// show, with `triggersSuccessBeep` set exactly when the cart changed.
    /// Only a `@MainActor` caller can run it, so the operation is safe to hand
    /// to the flow's own task.
    public let perform: @MainActor () async -> ScanSessionResolution

    public init(perform: @escaping @MainActor () async -> ScanSessionResolution) {
        self.perform = perform
    }
}

/// Result of one catalog read for a scanned or typed code, split at the cart
/// write so the commit boundary is a decision of the flow.
public enum ScanReadResolution: Sendable {
    /// Nothing to write: show this and finish. A settled read never mutates the
    /// cart and never beeps.
    case settled(ScanSessionResolution)

    /// The read found one sellable step. The flow commits it only while the
    /// session that asked is still current, exactly once.
    case commit(ScanCartCommit)
}

/// Grants explicit navigation away from the scan screen exactly once.
///
/// `Tutup`, `Lihat keranjang`, and `Tambah produk` all run the same sequence:
/// claim the gate, end the session, wait for an accepted cart write, then hand
/// over. The gate is shared by the screen, so a second tap, including a tap on a
/// different button, gets `false` and must not navigate. That is what stops a
/// double tap from opening the next screen before the cart write finished.
public struct ScanNavigationGate: Equatable, Sendable {
    /// True once an explicit navigation has been claimed.
    public private(set) var isNavigating = false

    public init() {}

    /// Claims this screen's one navigation. `false` means another tap already
    /// owns it, so the caller must do nothing at all.
    public mutating func claim() -> Bool {
        guard !isNavigating else { return false }
        isNavigating = true
        return true
    }
}

/// Portable main-actor scan coordinator governing camera deduplication, busy gating,
/// success-beep counting, and manual code submission without duplicating requests
/// or losing typed text.
///
/// Every camera callback, presence probe, and async lookup is bound to the token
/// of the session it belongs to. Ending the session invalidates the token before
/// the dedupe state is reset, so a callback that was queued while the screen was
/// closing, or a lookup that finishes after it, can neither act on the next
/// session nor beep for it.
///
/// A sale scan has one commit boundary: the read, then the write. A read that
/// finishes after the screen closed is dropped with no write and no beep. Once
/// the read found a sellable unit and the session was still live, the write is
/// accepted and runs to completion even if the screen closes during it, so the
/// cart and its one beep always agree and no unit is ever added silently.
@MainActor
public final class ScanFlowController {
    public private(set) var outcome: ScanSessionOutcome = .idle
    public var manualCode = ""
    public private(set) var lastDetectedCode: String?
    public private(set) var isWorking = false
    public private(set) var waitMessage: String?
    public private(set) var errorMessage: String?
    public private(set) var successBeepCount = 0
    public var onChange: (@MainActor () -> Void)?
    public var onSuccessBeep: (@MainActor () -> Void)?

    private var sessions: ScanSessionRegistry
    private var gate: ScanDeduplicator
    /// Token of the screen session. `nil` only after `endSession`.
    public private(set) var session: ScanSessionToken?

    /// True from the moment an accepted sale scan starts writing the cart until
    /// that write settles. `endSession()` cannot cancel it: a write that already
    /// started must finish with its one beep instead of leaving a silent unit in
    /// the cart.
    public private(set) var isCommitting = false

    /// Callers waiting for the accepted write to settle, in arrival order.
    private var commitWaiters: [CheckedContinuation<Void, Never>] = []

    public init(absenceProbesToRearm: Int = 3) {
        var sessions = ScanSessionRegistry()
        self.session = sessions.open()
        self.sessions = sessions
        self.gate = ScanDeduplicator(absenceProbesToRearm: absenceProbesToRearm)
    }

    /// Starts a fresh screen session. Any callback or lookup still in flight
    /// under the previous token is dropped.
    @discardableResult
    public func beginSession() -> ScanSessionToken {
        let token = sessions.open()
        session = token
        gate.reset()
        outcome = .idle
        lastDetectedCode = nil
        waitMessage = nil
        errorMessage = nil
        isWorking = false
        onChange?()
        return token
    }

    /// Ends the screen session. The token is invalidated before the dedupe is
    /// reset, so late events cannot touch the clean state.
    ///
    /// An accepted sale write that is already running is not cancelled: it
    /// finishes and plays its one beep, and its banner is dropped because this
    /// session no longer exists. A read that has not reached its commit boundary
    /// is cancelled with no cart write at all.
    public func endSession() {
        sessions.close()
        session = nil
        gate.reset()
        outcome = .idle
        lastDetectedCode = nil
        waitMessage = nil
        errorMessage = nil
        isWorking = false
        onChange?()
    }

    /// Waits for an accepted sale write to finish.
    ///
    /// An explicit navigation calls this after `endSession()` so the next screen
    /// always opens on the cart the scan committed, and the beep belongs to a
    /// step the owner saw accepted. It returns immediately when no write is in
    /// flight.
    public func waitForPendingCommit() async {
        guard isCommitting else { return }
        await withCheckedContinuation { continuation in
            commitWaiters.append(continuation)
        }
    }

    /// One camera callback. Repeated detections of a code already acted on are
    /// dropped until that code's own absence run completes.
    public func handleDetection(
        _ codes: [String],
        session: ScanSessionToken,
        requiresCatalogWork: Bool,
        resolver: @escaping @MainActor (String, Bool) async -> ScanReadResolution
    ) {
        guard sessions.isCurrent(session) else { return }
        // A decode is itself proof that something is visible, so it cancels any
        // absence run for the codes it carries.
        gate.noteVisible(codes)
        guard !isWorking else { return }
        guard let code = gate.record(codes) else { return }
        lastDetectedCode = code
        if requiresCatalogWork {
            isWorking = true
            onChange?()
        }
        Task {
            await resolve(
                code,
                fromCamera: true,
                requiresCatalogWork: requiresCatalogWork,
                session: session,
                resolver: resolver
            )
        }
    }

    /// One frame-presence probe. A probe is the only signal that re-arms a held
    /// code; a stale session, a late result, or an ambiguous frame is dropped.
    public func observePresence(_ probe: ScanFrameProbe, session: ScanSessionToken) {
        guard sessions.isCurrent(session) else { return }
        gate.observe(probe)
    }

    public func submitManualCode(
        requiresCatalogWork: Bool,
        resolver: @MainActor (String, Bool) async -> ScanReadResolution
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
            guard let session else { return }
            waitMessage = nil
            manualCode = ""
            lastDetectedCode = code
            onChange?()
            await resolve(
                code,
                fromCamera: false,
                requiresCatalogWork: requiresCatalogWork,
                session: session,
                resolver: resolver
            )
        }
    }

    public func scanAgain() {
        gate.reset()
        outcome = .idle
        lastDetectedCode = nil
        waitMessage = nil
        errorMessage = nil
        manualCode = ""
        onChange?()
    }

    /// Clears the match banner and rearms camera dedupe after the cashier taps
    /// `Batal` on the confirmation card, without altering `successBeepCount`.
    public func clearAfterUndo() {
        gate.reset()
        outcome = .idle
        lastDetectedCode = nil
        waitMessage = nil
        errorMessage = nil
        onChange?()
    }

    private func resolve(
        _ code: String,
        fromCamera: Bool,
        requiresCatalogWork: Bool,
        session: ScanSessionToken,
        resolver: @MainActor (String, Bool) async -> ScanReadResolution
    ) async {
        guard sessions.isCurrent(session) else { return }
        if !fromCamera && isWorking {
            waitMessage = ScanManualSubmission.busyMessage
            onChange?()
            return
        }
        if requiresCatalogWork {
            isWorking = true
            onChange?()
        }

        let read = await resolver(code, fromCamera)

        // The read is the last step before the cart can change. The screen may
        // have closed, or a new session may have begun, while it ran: drop the
        // scan here, with no write and no beep, because nothing was accepted.
        guard sessions.isCurrent(session) else { return }

        switch read {
        case .settled(let resolution):
            // A read-only outcome can report text, never an addition: it shows
            // its banner and never beeps.
            publish(resolution, session: session, requiresCatalogWork: requiresCatalogWork)

        case .commit(let commit):
            // Commit boundary crossed: the session was live when the read
            // found a sellable unit, so one unit is written and one beep plays.
            // Closing the screen mid-write cannot cancel or duplicate it; only
            // the banner is dropped, because its session is gone.
            await runCommit(commit, session: session, requiresCatalogWork: requiresCatalogWork)
        }
    }

    /// Runs one accepted cart write to completion and reports its result.
    private func runCommit(
        _ commit: ScanCartCommit,
        session: ScanSessionToken,
        requiresCatalogWork: Bool
    ) async {
        isCommitting = true
        onChange?()
        let resolution = await commit.perform()
        isCommitting = false
        finishCommitWaiters()
        onChange?()

        if resolution.triggersSuccessBeep {
            successBeepCount += 1
        }
        publish(resolution, session: session, requiresCatalogWork: requiresCatalogWork)
        if resolution.triggersSuccessBeep {
            onSuccessBeep?()
        }
        // A dead session keeps no banner, but the beep it already earned must
        // still be visible to whoever is counting it.
        onChange?()
    }

    /// Publishes a resolution only while the session that asked is still the
    /// current one. A dead session keeps its clean state for the next screen.
    private func publish(
        _ resolution: ScanSessionResolution,
        session: ScanSessionToken,
        requiresCatalogWork: Bool
    ) {
        guard sessions.isCurrent(session) else { return }
        if let updatedOutcome = resolution.outcome {
            outcome = updatedOutcome
        }
        errorMessage = resolution.errorMessage
        if requiresCatalogWork {
            isWorking = false
        }
        waitMessage = nil
        onChange?()
    }

    private func finishCommitWaiters() {
        guard !commitWaiters.isEmpty else { return }
        let waiting = commitWaiters
        commitWaiters.removeAll()
        for continuation in waiting {
            continuation.resume()
        }
    }
}
