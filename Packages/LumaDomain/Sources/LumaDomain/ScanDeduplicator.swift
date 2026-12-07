import Foundation

/// One frame-presence probe: what the camera could read in one video frame.
///
/// The probe is the only evidence that a barcode left the frame. A gap in
/// decode callbacks is never used as that evidence: `AVCaptureMetadataOutput`
/// goes quiet for motion, focus hunting, glare or a backgrounded app, which
/// looks exactly like a code that left and came back.
///
/// `sequence` is assigned at capture time and never reused, so a probe result
/// that reaches the main actor late can be recognised as older than one already
/// applied and dropped instead of reordering the evidence.
///
/// `hadUnreadableBarcode` marks a frame that held a barcode-shaped region whose
/// text Vision could not decode. Such a frame proves something is in front of
/// the camera but cannot say which code, so it contributes neither presence nor
/// absence for any code.
public struct ScanFrameProbe: Equatable, Sendable {
    public let sequence: UInt64
    public let codes: [String]
    public let hadUnreadableBarcode: Bool

    public init(sequence: UInt64, codes: [String], hadUnreadableBarcode: Bool = false) {
        self.sequence = sequence
        self.codes = codes
        self.hadUnreadableBarcode = hadUnreadableBarcode
    }
}

/// Decides which camera detections are worth acting on (SCN-01).
///
/// One deliberate scan adds one unit. A code that has already acted stays
/// blocked while it is still in front of the camera, and a gap in decode
/// callbacks is never treated as the code leaving.
///
/// Blocking is per code, not per frame. Each blocked code needs its own run of
/// consecutive probes in which it was absent, so `A` may leave and be aimed
/// again while `B` stays in the frame: `A` re-arms after its own run, `B` stays
/// blocked because every probe still sees it.
///
/// There is deliberately no clock in this type. A timeout cannot tell "the code
/// left" apart from "the decoder went quiet", and those two cases must lead to
/// different behaviour.
public struct ScanDeduplicator: Equatable, Sendable {
    /// Consecutive probes a code must be absent for before it can be scanned
    /// again. Three probes at the probe frame rate (5 Hz) is short enough to
    /// feel instant when the owner re-aims and long enough that one blurred
    /// frame cannot re-arm a code that never left.
    public let absenceProbesToRearm: Int

    /// Codes that already acted and cannot act again until they leave the frame.
    public private(set) var blockedCodes: Set<String> = []

    /// Per-code count of consecutive probes in which that code was absent.
    /// Entries exist only for blocked codes and are dropped as soon as the code
    /// re-arms.
    public private(set) var absentProbeStreaks: [String: Int] = [:]

    /// Sequence of the newest probe applied. Older probe results are dropped.
    public private(set) var lastProbeSequence: UInt64 = 0

    /// Probe results dropped because a newer one had already been applied.
    public private(set) var droppedProbeCount = 0

    public init(absenceProbesToRearm: Int = 3) {
        self.absenceProbesToRearm = max(1, absenceProbesToRearm)
    }

    /// Feeds one decode callback and returns the code to act on, or `nil`.
    ///
    /// At most one code is returned per call, so a frame holding two barcodes
    /// can never add two units at once. A decoded code is proof that it is
    /// still visible, so its own absence run restarts.
    public mutating func record(_ codes: [String]) -> String? {
        let visible = codes.compactMap(BarcodeText.normalize)
        guard !visible.isEmpty else { return nil }
        for code in visible where absentProbeStreaks[code] != nil {
            absentProbeStreaks[code] = 0
        }
        for code in visible where !blockedCodes.contains(code) {
            blockedCodes.insert(code)
            return code
        }
        return nil
    }

    /// A decode arrived while the owner is still working on the previous one.
    /// No new code is consumed, but the frame is not empty, so each decoded
    /// code's absence run restarts.
    public mutating func noteVisible(_ codes: [String]) {
        for code in codes.compactMap(BarcodeText.normalize) where absentProbeStreaks[code] != nil {
            absentProbeStreaks[code] = 0
        }
    }

    /// One frame-presence probe.
    ///
    /// A code seen in the frame restarts its own run and stays blocked. A
    /// blocked code that is missing from an unambiguous frame gets one more
    /// absence count, and re-arms when its own run completes; codes still
    /// visible in that frame are untouched. A stale result, a duplicate, or a
    /// frame with an unreadable barcode changes nothing.
    public mutating func observe(_ probe: ScanFrameProbe) {
        guard probe.sequence > lastProbeSequence else {
            droppedProbeCount += 1
            return
        }
        lastProbeSequence = probe.sequence

        let visible = Set(probe.codes.compactMap(BarcodeText.normalize))
        for code in visible where absentProbeStreaks[code] != nil {
            absentProbeStreaks[code] = 0
        }
        // Something was there but could not be read: it may be one of the held
        // codes, so this frame is no evidence that anything left.
        guard !probe.hadUnreadableBarcode else { return }

        for code in blockedCodes.subtracting(visible) {
            let streak = (absentProbeStreaks[code] ?? 0) + 1
            if streak >= absenceProbesToRearm {
                blockedCodes.remove(code)
                absentProbeStreaks[code] = nil
            } else {
                absentProbeStreaks[code] = streak
            }
        }
    }

    /// Rearms every code. Called when the scan screen closes, when the session is
    /// restarted, or when the owner explicitly asks to scan again.
    public mutating func reset() {
        blockedCodes.removeAll()
        absentProbeStreaks.removeAll()
        lastProbeSequence = 0
        droppedProbeCount = 0
    }
}
