#if os(iOS)
import AVFoundation
import ImageIO
import LumaDomain
import SwiftUI
import Vision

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
///
/// Two things keep a closing scan screen from acting on its own work:
///
/// 1. `stop()` invalidates the session token and clears both handlers on the
///    main actor, before the session actually stops. A metadata callback that
///    was already queued by `metadataQueue` runs afterwards and finds no
///    handler, so it cannot reset-then-add against the next screen.
/// 2. `start()` returns the token it issued. A caller that sees a different
///    `currentSession` after the await knows a `stop()` landed mid-start and
///    must not treat the camera as running.
@MainActor
final class AVFoundationBarcodeSource: NSObject, BarcodeSource {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lumaretail.scan.session")
    private let metadataQueue = DispatchQueue(label: "com.lumaretail.scan.metadata")
    private let presenceQueue = DispatchQueue(label: "com.lumaretail.scan.presence")

    /// The presence probe runs far below the decode rate: it only answers
    /// "which barcodes are in the frame", so 5 Hz is plenty and keeps Vision off
    /// the battery. It also stamps every frame it probes, so a result that
    /// reaches the main actor late can be recognised and dropped.
    private let probeThrottle = ProbeThrottle(interval: 0.2)

    private var device: AVCaptureDevice?
    private var registry = ScanSessionRegistry()
    private var onDetectHandler: (@MainActor (ScanSessionToken, [String]) -> Void)?
    private var onPresenceHandler: (@MainActor (ScanSessionToken, ScanFrameProbe) -> Void)?
    private var presenceOutput: AVCaptureVideoDataOutput?
    private var presenceProbeEnabled = false
    private var isConfigured = false

    private(set) var status: BarcodeSourceStatus = .unavailable
    private(set) var isTorchOn = false

    var currentSession: ScanSessionToken? { registry.current }

    /// False when the device or session refused the video data output. Decode
    /// still works; only the leave-the-frame signal is missing, and the scan
    /// screen then never re-arms a code automatically.
    var hasPresenceProbe: Bool { presenceProbeEnabled }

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

    func start(
        onDetect: @escaping @MainActor (ScanSessionToken, [String]) -> Void,
        onPresence: @escaping @MainActor (ScanSessionToken, ScanFrameProbe) -> Void
    ) async -> BarcodeSourceStart {
        // A start always begins a new camera session; anything queued by the
        // previous one is stale from this point on.
        registry.close()
        onDetectHandler = nil
        onPresenceHandler = nil
        status = .unavailable

        let sessionToken = registry.open()

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            // A stop() while the permission sheet was up wins: do not open the
            // camera behind a screen that is already closing.
            guard registry.isCurrent(sessionToken) else {
                return BarcodeSourceStart(status: .unavailable, session: nil)
            }
            guard granted else {
                status = .denied
                registry.close()
                return BarcodeSourceStart(status: .denied, session: nil)
            }
        case .denied, .restricted:
            status = .denied
            registry.close()
            return BarcodeSourceStart(status: .denied, session: nil)
        @unknown default:
            status = .denied
            registry.close()
            return BarcodeSourceStart(status: .denied, session: nil)
        }

        do {
            if !isConfigured {
                try configure()
                isConfigured = true
            }
        } catch {
            status = .failed("Kamera gagal disiapkan.")
            registry.close()
            return BarcodeSourceStart(status: status, session: nil)
        }

        guard registry.isCurrent(sessionToken) else {
            return BarcodeSourceStart(status: .unavailable, session: nil)
        }

        onDetectHandler = onDetect
        onPresenceHandler = onPresence

        let session = self.session
        sessionQueue.async {
            if !session.isRunning {
                session.startRunning()
            }
        }
        status = .ready
        return BarcodeSourceStart(status: .ready, session: sessionToken)
    }

    func stop() {
        // Order matters: invalidate the token and drop the handlers first, so a
        // callback that is already on its way to the main actor is rejected
        // before the scan screen resets its dedupe state.
        registry.close()
        onDetectHandler = nil
        onPresenceHandler = nil
        setTorch(false)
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
        let presence = AVCaptureVideoDataOutput()
        presence.alwaysDiscardsLateVideoFrames = true
        presence.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high

        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw BarcodeSourceError.unsupportedConfiguration
        }
        session.addInput(input)
        session.addOutput(output)

        // The frame-presence probe is an addition, never a requirement: without
        // it the scan screen keeps decoding and simply never re-arms a held code
        // on its own (manual review and `Scan lagi` still work).
        if session.canAddOutput(presence) {
            session.addOutput(presence)
            presence.setSampleBufferDelegate(self, queue: presenceQueue)
            presenceOutput = presence
            presenceProbeEnabled = true
        } else {
            presenceProbeEnabled = false
        }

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
        Task { @MainActor [weak self] in
            self?.deliver(codes)
        }
    }

    @MainActor
    private func deliver(_ codes: [String]) {
        // The token was captured with the handler; after `stop()` both are gone.
        guard status == .ready, let token = registry.current, let handler = onDetectHandler else {
            return
        }
        handler(token, codes)
    }
}

extension AVFoundationBarcodeSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Frame-presence probe.
    ///
    /// `AVCaptureMetadataOutput` cannot report "no barcode here": it simply stops
    /// calling back, which is indistinguishable from a slow focus hunt or a
    /// backgrounded app. A video frame arrives whether a barcode is present or
    /// not, and Vision can say so, which gives the scan screen the one signal it
    /// was missing: which codes are in the frame.
    ///
    /// The sequence is taken before Vision runs, so it follows capture order no
    /// matter how long a probe takes. A frame whose barcode region Vision could
    /// not decode is flagged instead of being reported as an empty frame.
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard seconds.isFinite,
              let sequence = probeThrottle.claimSequence(at: seconds)
        else { return }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.ean13, .ean8, .upce, .code128]
        // The back camera delivers a landscape buffer that is rotated 90°
        // clockwise relative to the portrait UI.
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
        do {
            try handler.perform([request])
        } catch {
            // A failed probe is not evidence about the frame: the sequence is
            // spent and nothing is reported.
            return
        }
        let results = request.results ?? []
        let codes: [String] = results.compactMap { $0.payloadStringValue }
        let probe = ScanFrameProbe(
            sequence: sequence,
            codes: codes,
            hadUnreadableBarcode: codes.count < results.count
        )
        Task { @MainActor [weak self] in
            self?.deliverPresence(probe)
        }
    }

    @MainActor
    private func deliverPresence(_ probe: ScanFrameProbe) {
        guard status == .ready, let token = registry.current, let handler = onPresenceHandler else {
            return
        }
        handler(token, probe)
    }
}

/// Throttles the presence probe to a fixed interval on the sample-buffer queue
/// and stamps every probe it allows.
///
/// The buffer queue is the only writer; the type is marked `@unchecked Sendable`
/// so the delegate can hold it across the nonisolated boundary. The counter is
/// never reset while the source lives, so a probe from a later frame always has
/// a higher sequence than one from an earlier frame, even across a stop/start.
private final class ProbeThrottle: @unchecked Sendable {
    private let interval: Double
    private var lastSeconds: Double = -.infinity
    private var issued: UInt64 = 0

    init(interval: Double) {
        self.interval = interval
    }

    /// The sequence for this frame, or `nil` when the probe interval has not
    /// passed yet.
    func claimSequence(at seconds: Double) -> UInt64? {
        guard seconds - lastSeconds >= interval else { return nil }
        lastSeconds = seconds
        issued &+= 1
        return issued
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
