#if os(iOS)
import AVFoundation
import SwiftUI

/// AVFoundation metadata capture behind `BarcodeSource` (Technical
/// Requirements §5).
///
/// Only the four symbologies the requirements name are requested: EAN-13,
/// EAN-8, UPC-E and Code 128. UPC-A is reported by AVFoundation as an EAN-13
/// with a leading zero, and because the code stays text that zero is preserved.
///
/// Configuration happens once; the session runs on its own queue and is stopped
/// when the view closes or the app becomes inactive, so the camera is never
/// left running in the background.
@MainActor
final class AVFoundationBarcodeSource: NSObject, BarcodeSource {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lumaretail.scan.session")
    private let metadataQueue = DispatchQueue(label: "com.lumaretail.scan.metadata")

    private var device: AVCaptureDevice?
    private var onDetect: (@MainActor ([String]) -> Void)?
    private var isConfigured = false

    private(set) var status: BarcodeSourceStatus = .unavailable
    private(set) var isTorchOn = false

    var supportsTorch: Bool {
        guard let device else { return false }
        return device.hasTorch && device.isTorchAvailable
    }

    var supportsZoom: Bool {
        guard let device else { return false }
        return device.maxAvailableVideoZoomFactor > 1
    }

    var maxZoomFactor: CGFloat {
        CGFloat(min(device?.maxAvailableVideoZoomFactor ?? 1, 5))
    }

    /// The session the preview layer displays. Only the preview view uses it.
    var previewSession: AVCaptureSession { session }

    func start(onDetect: @escaping @MainActor ([String]) -> Void) async -> BarcodeSourceStatus {
        self.onDetect = onDetect

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard granted else {
                status = .denied
                return status
            }
        case .denied, .restricted:
            status = .denied
            return status
        @unknown default:
            status = .denied
            return status
        }

        do {
            if !isConfigured {
                try configure()
                isConfigured = true
            }
        } catch {
            status = .failed("Kamera gagal disiapkan.")
            return status
        }

        let session = self.session
        sessionQueue.async {
            if !session.isRunning {
                session.startRunning()
            }
        }
        status = .ready
        return status
    }

    func stop() {
        let session = self.session
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
        status = .unavailable
    }

    func setTorch(_ isOn: Bool) {
        guard let device, device.hasTorch, device.isTorchAvailable else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = isOn ? .on : .off
            device.unlockForConfiguration()
            isTorchOn = isOn
        } catch {
            isTorchOn = false
        }
    }

    func setZoom(factor: CGFloat) {
        guard let device else { return }
        let clamped = max(1, min(factor, CGFloat(device.maxAvailableVideoZoomFactor)))
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
        } catch {
            // Zoom is a convenience; the scan still works at the default factor.
        }
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .back
        ) else {
            throw BarcodeSourceError.noCamera
        }
        self.device = device

        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureMetadataOutput()

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high

        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw BarcodeSourceError.unsupportedConfiguration
        }
        session.addInput(input)
        session.addOutput(output)

        output.setMetadataObjectsDelegate(self, queue: metadataQueue)
        let wanted: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce, .code128]
        let available = output.availableMetadataObjectTypes
        let usable = wanted.filter { available.contains($0) }
        // Keep the default set when none of the four is reported, instead of
        // clearing the list and detecting nothing.
        if !usable.isEmpty {
            output.metadataObjectTypes = usable
        }
    }
}

extension AVFoundationBarcodeSource: AVCaptureMetadataOutputObjectsDelegate {
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        // One callback can hold several objects; the model decides which codes
        // to act on, and at most one per frame.
        let codes: [String] = metadataObjects.compactMap { object in
            guard let readable = object as? AVMetadataMachineReadableCodeObject else {
                return nil
            }
            return readable.stringValue
        }
        guard !codes.isEmpty else { return }
        Task { @MainActor in
            self.onDetect?(codes)
        }
    }
}

private enum BarcodeSourceError: Error {
    case noCamera
    case unsupportedConfiguration
}

/// The live preview behind the D12 aiming frame.
struct BarcodeCameraPreview: UIViewRepresentable {
    let source: AVFoundationBarcodeSource

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = source.previewSession
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.previewLayer.session !== source.previewSession {
            uiView.previewLayer.session = source.previewSession
        }
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}
#endif
