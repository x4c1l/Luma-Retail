import CoreGraphics
import Foundation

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

/// The thin camera boundary the scan screen depends on (Technical
/// Requirements §5).
///
/// The real implementation lives in a separate file behind `#if os(iOS)`, so
/// the decision logic and the SwiftUI layout stay parsable and testable on
/// Linux. The only value that crosses the boundary is text: the codes seen in
/// one metadata callback.
@MainActor
protocol BarcodeSource: AnyObject {
    var status: BarcodeSourceStatus { get }
    var supportsTorch: Bool { get }
    var isTorchOn: Bool { get }
    var supportsZoom: Bool { get }
    var maxZoomFactor: CGFloat { get }

    /// Requests permission if needed, starts the session and reports every
    /// metadata callback. Returns the resulting status.
    func start(onDetect: @escaping @MainActor ([String]) -> Void) async -> BarcodeSourceStatus
    /// Stops the session. Called when the view closes or the app goes inactive.
    func stop()
    func setTorch(_ isOn: Bool)
    func setZoom(factor: CGFloat)
}

/// Used when the build has no camera support at all. Manual entry still works.
@MainActor
final class UnavailableBarcodeSource: BarcodeSource {
    private(set) var status: BarcodeSourceStatus = .unavailable
    let supportsTorch = false
    let isTorchOn = false
    let supportsZoom = false
    let maxZoomFactor: CGFloat = 1

    func start(onDetect: @escaping @MainActor ([String]) -> Void) async -> BarcodeSourceStatus {
        status = .unavailable
        return status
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
