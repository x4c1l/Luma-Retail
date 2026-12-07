import Foundation

/// Decides which camera detections are worth acting on (SCN-01).
///
/// One deliberate scan adds one unit. A code that has already acted stays
/// blocked while it is still in front of the camera, and a gap in decode
/// callbacks is never treated as the code leaving: `AVCaptureMetadataOutput`
/// stops sending callbacks when it has nothing to decode (motion, focus
/// hunting, glare, a backgrounded app), and that looks exactly like a code that
/// left and came back.
///
/// The only re-arm trigger is an explicit absence report from the frame
/// presence probe: `absenceProbesToRearm` consecutive probes that see no
/// barcode anywhere in the frame. A single blurry or late probe never re-arms a
/// held code.
///
/// There is deliberately no clock in this type. A timeout cannot tell "the code
/// left" apart from "the decoder went quiet", and those two cases must lead to
/// different behaviour.
public struct ScanDeduplicator: Equatable, Sendable {
    /// Consecutive empty presence probes required before a held code can be
    /// scanned again. Three probes at the probe's frame rate is short enough to
    /// feel instant when the owner re-aims and long enough that one blurred
    /// frame cannot re-arm a code that never left.
    public let absenceProbesToRearm: Int

    /// Codes that already acted and cannot act again until they leave the frame.
    public private(set) var blockedCodes: Set<String> = []

    /// Consecutive presence probes that found no barcode.
    public private(set) var emptyProbeStreak = 0

    public init(absenceProbesToRearm: Int = 3) {
        self.absenceProbesToRearm = max(1, absenceProbesToRearm)
    }

    /// Feeds one decode callback and returns the code to act on, or `nil`.
    ///
    /// At most one code is returned per call, so a frame holding two barcodes
    /// can never add two units at once. A decoded code also proves something is
    /// visible, so it drops the absence streak.
    public mutating func record(_ codes: [String]) -> String? {
        let visible = codes.compactMap(BarcodeText.normalize)
        guard !visible.isEmpty else { return nil }
        emptyProbeStreak = 0
        for code in visible where !blockedCodes.contains(code) {
            blockedCodes.insert(code)
            return code
        }
        return nil
    }

    /// A decode arrived while the owner is still working on the previous one.
    /// No new code is consumed, but the frame is not empty, so the absence
    /// streak is dropped.
    public mutating func noteVisible(_ codes: [String]) {
        guard !codes.compactMap(BarcodeText.normalize).isEmpty else { return }
        emptyProbeStreak = 0
    }

    /// One presence probe that found no barcode anywhere in the frame.
    ///
    /// Only a full run of these re-arms codes that have already acted. The run
    /// survives a re-arm, so extra empty probes are harmless until something
    /// becomes visible again.
    public mutating func observeAbsence() {
        emptyProbeStreak += 1
        guard emptyProbeStreak >= absenceProbesToRearm else { return }
        blockedCodes.removeAll()
    }

    /// One presence probe result: the codes visible in the frame, or none.
    public mutating func observePresence(_ codes: [String]) {
        if codes.compactMap(BarcodeText.normalize).isEmpty {
            observeAbsence()
        } else {
            noteVisible(codes)
        }
    }

    /// Rearms every code. Called when the scan screen closes, when the session is
    /// restarted, or when the owner explicitly asks to scan again.
    public mutating func reset() {
        blockedCodes.removeAll()
        emptyProbeStreak = 0
    }
}
