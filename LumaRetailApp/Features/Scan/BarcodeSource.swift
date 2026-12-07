import CoreGraphics
import Foundation
import LumaDomain

/// State of the camera behind D12.
enum BarcodeSourceStatus: Equatable {
    /// Preview and metadata output are running.
    case ready
    /// The owner refused camera access; manual entry must still work.
    case denied
    /// No camera on this device, or this build has no camera support.
    case unavailable
    /// A camera exists but could not be configured.
    case failed(String)

    var message: String? {
        switch self {
        case .ready:
            return nil
        case .denied:
            return "Izin kamera ditolak. Ketik kode barcode di bawah; penjualan tetap bisa jalan."
        case .unavailable:
            return "Kamera tidak tersedia di perangkat ini. Ketik kode barcode di bawah."
        case .failed:
            return "Kamera gagal disiapkan. Ketik kode barcode di bawah."
        }
    }
}

/// Result of one `start()` call. The session is the token the source issued; it
/// is `nil` when the camera never started. A caller must compare it with
/// `currentSession` before trusting the status, because a `stop()` that lands
/// while `start()` is awaiting permission makes the result stale.
struct BarcodeSourceStart: Equatable {
    let status: BarcodeSourceStatus
    let session: ScanSessionToken?
}

/// The thin camera boundary the scan screen depends on (Technical
/// Requirements §5).
///
/// The real implementation lives in a separate file behind `#if os(iOS)`, so
/// the decision logic and the SwiftUI layout stay parsable and testable on
/// Linux. Two values cross the boundary: the codes in one decode callback, and
/// a frame-presence probe carrying the codes one video frame could read, its
/// capture sequence, and whether the frame held an undecodable barcode.
///
/// Both callbacks carry the session token they belong to. `stop()` invalidates
/// that token and drops the handlers on the main actor, so a callback already
/// queued by the camera queue cannot reach the next session.
@MainActor
protocol BarcodeSource: AnyObject {
    var status: BarcodeSourceStatus { get }
    var currentSession: ScanSessionToken? { get }
    var supportsTorch: Bool { get }
    var isTorchOn: Bool { get }
    var supportsZoom: Bool { get }
    var maxZoomFactor: CGFloat { get }

    /// Requests permission if needed, starts the session and reports every
    /// metadata callback and every presence probe. Returns the resulting status
    /// and the session token it belongs to.
    func start(
        onDetect: @escaping @MainActor (ScanSessionToken, [String]) -> Void,
        onPresence: @escaping @MainActor (ScanSessionToken, ScanFrameProbe) -> Void
    ) async -> BarcodeSourceStart
    /// Stops the session and invalidates its token. Called when the view closes
    /// or the app goes inactive.
    func stop()
    func setTorch(_ isOn: Bool)
    func setZoom(factor: CGFloat)
}

/// Used when the build has no camera support at all. Manual entry still works.
@MainActor
final class UnavailableBarcodeSource: BarcodeSource {
    private(set) var status: BarcodeSourceStatus = .unavailable
    let currentSession: ScanSessionToken? = nil
    let supportsTorch = false
    let isTorchOn = false
    let supportsZoom = false
    let maxZoomFactor: CGFloat = 1

    func start(
        onDetect: @escaping @MainActor (ScanSessionToken, [String]) -> Void,
        onPresence: @escaping @MainActor (ScanSessionToken, ScanFrameProbe) -> Void
    ) async -> BarcodeSourceStart {
        status = .unavailable
        return BarcodeSourceStart(status: .unavailable, session: nil)
    }

    func stop() {}
    func setTorch(_ isOn: Bool) {}
    func setZoom(factor: CGFloat) {}
}

enum BarcodeSourceFactory {
    /// The AVFoundation source on iOS, the unavailable stub everywhere else.
    @MainActor
    static func make() -> any BarcodeSource {
        #if os(iOS)
        return AVFoundationBarcodeSource()
        #else
        return UnavailableBarcodeSource()
        #endif
    }
}
