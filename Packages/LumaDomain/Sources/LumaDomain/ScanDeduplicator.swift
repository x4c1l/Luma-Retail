import Foundation

/// Decides which camera detections are worth acting on (SCN-01).
///
/// One deliberate scan adds one unit. While the same code stays in the frame,
/// or returns before the owner has moved the phone away, it adds nothing. The
/// code can be acted on again after it has left the frame for `absenceWindow`
/// seconds or after the scan view is closed.
///
/// Time is passed in by the caller: no wall clock, no timer, so the rule is
/// fully testable.
public struct ScanDeduplicator: Equatable, Sendable {
    /// How long a code must stay out of the frame before it can trigger again.
    public let absenceWindow: TimeInterval

    /// Code to the last time it was seen, for codes already acted on.
    private var lastSeen: [String: TimeInterval] = [:]

    public init(absenceWindow: TimeInterval = 2) {
        self.absenceWindow = absenceWindow
    }

    /// Feeds one camera callback and returns the code to act on, or `nil` when
    /// the frame must be ignored.
    ///
    /// At most one code is returned per call, so a frame holding two barcodes
    /// can never add two units at once.
    ///
    /// Note on real `AVCaptureMetadataOutput` behavior: once a barcode leaves the
    /// field of view, AVFoundation stops emitting callbacks while no barcode is
    /// visible and only fires again when a barcode re-enters the frame. Expiring
    /// sightings whose gap is at least `absenceWindow` before checking `visibleSet`
    /// ensures a deliberate re-aim after leaving view is recognized even when zero
    /// empty frames arrived in between, while a barcode held continuously in view
    /// refreshes `lastSeen` every frame (`<< absenceWindow`) and never repeats.
    public mutating func record(_ codes: [String], at elapsed: TimeInterval) -> String? {
        let visible = codes.compactMap(BarcodeText.normalize)
        let visibleSet = Set(visible)

        expireStaleSightings(at: elapsed)

        // A code still in the frame keeps its sighting fresh, so a code that
        // never leaves is never repeated.
        for code in visibleSet where lastSeen[code] != nil {
            lastSeen[code] = elapsed
        }

        for code in visible where lastSeen[code] == nil {
            lastSeen[code] = elapsed
            return code
        }
        return nil
    }

    /// Refreshes sightings for already-blocked codes while a catalog lookup is
    /// still in flight, without consuming any newly visible untracked barcode.
    ///
    /// Stale sightings are expired first so a barcode that already left view for
    /// `absenceWindow` and just returned during an in-flight lookup is not
    /// silently re-blocked before `record(_:at:)` can act on it.
    public mutating func refreshVisible(_ codes: [String], at elapsed: TimeInterval) {
        let visibleSet = Set(codes.compactMap(BarcodeText.normalize))
        expireStaleSightings(at: elapsed)
        for code in visibleSet where lastSeen[code] != nil {
            lastSeen[code] = elapsed
        }
    }

    private mutating func expireStaleSightings(at elapsed: TimeInterval) {
        for code in Array(lastSeen.keys) {
            if let seen = lastSeen[code], elapsed - seen >= absenceWindow {
                lastSeen.removeValue(forKey: code)
            }
        }
    }

    /// Rearms every code. Called when the scan view closes or restarts.
    public mutating func reset() {
        lastSeen.removeAll()
    }

    /// Codes that currently add nothing until they leave the frame.
    public var blockedCodes: Set<String> {
        Set(lastSeen.keys)
    }
}
