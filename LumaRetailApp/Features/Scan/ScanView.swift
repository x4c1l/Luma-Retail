import SwiftUI
import LumaDomain
import LumaStore
#if os(iOS)
import UIKit
#endif

/// D12 Scan barcode: camera with a framed corner-bracket reticle, circular
/// action bar matching IMG_4098 hierarchy with Luma visuals, explicit context
/// label, non-color status banners, and always-usable manual entry.
///
/// The camera stops when the view closes or the app leaves the foreground. If
/// the camera is denied or missing, manual code entry keeps sales working.
struct ScanView: View {
    @StateObject private var model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @FocusState private var manualFieldFocused: Bool

    @State private var source: (any BarcodeSource)?
    @State private var status: BarcodeSourceStatus = .unavailable
    @State private var zoom: CGFloat = 1
    @State private var isTorchOn = false
    @State private var feedbackTrigger = 0

    /// Opens D07 with the unknown code prefilled.
    private let onAddProduct: (String) -> Void
    /// Lookup mode: open the matched product.
    private let onOpenProduct: (UUID) -> Void
    /// Capture mode: fill the form field.
    private let onCaptured: (String) -> Void
    /// Sale mode: open or return to the active cart from the confirmation strip.
    private let onOpenCart: (() -> Void)?

    init(
        store: any BarcodeStore,
        mode: ScanMode,
        cart: CartModel? = nil,
        onAddProduct: @escaping (String) -> Void,
        onOpenProduct: @escaping (UUID) -> Void,
        onCaptured: @escaping (String) -> Void,
        onOpenCart: (() -> Void)? = nil
    ) {
        _model = StateObject(
            wrappedValue: ScanModel(store: store, mode: mode, cart: cart)
        )
        self.onAddProduct = onAddProduct
        self.onOpenProduct = onOpenProduct
        self.onCaptured = onCaptured
        self.onOpenCart = onOpenCart
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    cameraCard

                    contextHeader

                    statusBanner

                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    result

                    manualEntry
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Scan barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { close() }
                        .accessibilityIdentifier("scan-close")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Selesai") { manualFieldFocused = false }
                        .tint(LumaTheme.forest)
                }
            }
        }
        .sensoryFeedback(.success, trigger: feedbackTrigger)
        .task { await startCamera() }
        .onDisappear {
            source?.stop()
            isTorchOn = false
            model.finish()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await startCamera() }
            case .inactive, .background:
                source?.stop()
                isTorchOn = false
                status = .unavailable
            @unknown default:
                source?.stop()
            }
        }
        .onChange(of: model.outcome) { _, outcome in
            announceOutcome(outcome)
            switch outcome {
            case .matched(let productID, _):
                onOpenProduct(productID)
                dismiss()
            case .captured(let code):
                onCaptured(code)
                dismiss()
            default:
                break
            }
        }
        .onChange(of: model.waitMessage) { _, message in
            #if os(iOS)
            if let message {
                UIAccessibility.post(notification: .announcement, argument: message)
            }
            #endif
        }
    }

    // MARK: - Camera & Controls (IMG_4098 hierarchy)

    private var cameraCard: some View {
        VStack(spacing: 0) {
            preview

            circularControlBar
                .padding(.vertical, 14)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(LumaTheme.ink)
        }
        .clipShape(RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.15))
        )
    }

    private var preview: some View {
        ZStack {
            #if os(iOS)
            if status == .ready, let avSource = source as? AVFoundationBarcodeSource {
                BarcodeCameraPreview(source: avSource)
            } else {
                placeholder
            }
            #else
            placeholder
            #endif

            ScanReticleCorners()
                .stroke(
                    status == .ready ? LumaTheme.paper : LumaTheme.paper.opacity(0.45),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 220, height: 132)
                .accessibilityHidden(true)

            VStack {
                HStack(spacing: 6) {
                    Image(systemName: statusIcon)
                    Text(statusPillText)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(LumaTheme.paper)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(LumaTheme.ink.opacity(0.68), in: Capsule())
                .padding(.top, 12)

                Spacer()

                if status == .ready {
                    Text("Letakkan barcode di dalam bingkai")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LumaTheme.paper)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LumaTheme.ink.opacity(0.68), in: Capsule())
                        .padding(.bottom, 12)
                }
            }
        }
        .frame(height: 268)
        .frame(maxWidth: .infinity)
        .background(Color.black)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pratinjau kamera scan barcode, \(statusPillText)")
        .accessibilityIdentifier("scan-preview")
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: status == .denied ? "exclamationmark.shield" : "camera.metering.unknown")
                .font(.system(size: 34))
                .foregroundStyle(LumaTheme.paper.opacity(0.75))
            Text(status == .denied ? "Izin kamera ditolak" : "Kamera tidak aktif")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.paper.opacity(0.75))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Four circular controls matching IMG_4098: Scanner, Ketik kode, Senter, Zoom.
    private var circularControlBar: some View {
        HStack(spacing: 8) {
            circularControlButton(
                title: "Scanner",
                icon: "barcode.viewfinder",
                isActive: model.outcome == .idle,
                isEnabled: true,
                accessibilityLabel: "Mode scanner",
                accessibilityHint: "Siapkan ulang pemindaian kamera",
                identifier: "scan-control-scanner"
            ) {
                manualFieldFocused = false
                model.scanAgain()
                if status != .ready {
                    Task { await startCamera() }
                }
            }

            circularControlButton(
                title: "Ketik kode",
                icon: "keyboard",
                isActive: manualFieldFocused,
                isEnabled: true,
                accessibilityLabel: "Ketik kode manual",
                accessibilityHint: "Fokuskan kolom pengetikan kode barcode",
                identifier: "scan-control-type"
            ) {
                manualFieldFocused = true
            }

            circularControlButton(
                title: "Senter",
                icon: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                isActive: isTorchOn,
                isEnabled: canToggleTorch,
                accessibilityLabel: canToggleTorch
                    ? (isTorchOn ? "Matikan senter" : "Nyalakan senter")
                    : "Senter tidak tersedia",
                accessibilityHint: canToggleTorch
                    ? "Menyalakan atau mematikan lampu kamera"
                    : "Memerlukan kamera aktif dengan lampu senter",
                identifier: "scan-control-torch"
            ) {
                isTorchOn.toggle()
                source?.setTorch(isTorchOn)
            }

            circularControlButton(
                title: "Zoom",
                textBadge: ScanZoomCycle.label(for: Double(zoom)),
                isActive: zoom > 1.05,
                isEnabled: canAdjustZoom,
                accessibilityLabel: canAdjustZoom
                    ? "Zoom \(ScanZoomCycle.label(for: Double(zoom)))"
                    : "Zoom tidak tersedia",
                accessibilityHint: canAdjustZoom
                    ? "Ganti perbesaran kamera"
                    : "Memerlukan kamera aktif dengan dukungan zoom",
                identifier: "scan-control-zoom"
            ) {
                let maxZoom = Double(source?.maxZoomFactor ?? 1)
                let next = ScanZoomCycle.nextZoom(after: Double(zoom), maxZoomFactor: maxZoom)
                zoom = CGFloat(next)
                source?.setZoom(factor: zoom)
            }
        }
    }

    private func circularControlButton(
        title: String,
        icon: String? = nil,
        textBadge: String? = nil,
        isActive: Bool,
        isEnabled: Bool,
        accessibilityLabel: String,
        accessibilityHint: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(
                            isActive
                                ? LumaTheme.forest
                                : LumaTheme.paper.opacity(isEnabled ? 0.16 : 0.08)
                        )
                        .frame(width: LumaTheme.minimumHitTarget + 4, height: LumaTheme.minimumHitTarget + 4)

                    if let textBadge {
                        Text(textBadge)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(LumaTheme.paper.opacity(isEnabled ? 1 : 0.4))
                    } else if let icon {
                        Image(systemName: icon)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(LumaTheme.paper.opacity(isEnabled ? 1 : 0.4))
                    }
                }
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LumaTheme.paper.opacity(isEnabled ? 0.92 : 0.45))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
        .accessibilityIdentifier(identifier)
    }

    private var canToggleTorch: Bool {
        status == .ready && source?.supportsTorch == true
    }

    private var canAdjustZoom: Bool {
        status == .ready && source?.supportsZoom == true && (source?.maxZoomFactor ?? 1) > 1
    }

    private var statusIcon: String {
        if model.isWorking { return "hourglass" }
        switch status {
        case .ready: return "barcode.viewfinder"
        case .denied: return "exclamationmark.shield.fill"
        case .unavailable, .failed: return "video.slash.fill"
        }
    }

    private var statusPillText: String {
        if model.isWorking { return "Memeriksa kode…" }
        switch status {
        case .ready: return "Siap memindai"
        case .denied: return "Izin kamera ditolak"
        case .unavailable: return "Kamera tidak tersedia"
        case .failed: return "Kamera gagal disiapkan"
        }
    }

    // MARK: - Context & Status

    private var contextHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.modeTitle)
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("scan-mode-title")
            Text(model.modeHelper)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let message = status.message {
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    message,
                    systemImage: status == .denied ? "exclamationmark.shield.fill" : "video.slash.fill"
                )
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink)
                .fixedSize(horizontal: false, vertical: true)

                if status == .denied {
                    #if os(iOS)
                    Button {
                        if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                            openURL(settingsURL)
                        }
                    } label: {
                        Label("Buka Pengaturan", systemImage: "gearshape")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
                    .accessibilityIdentifier("scan-open-settings")
                    #endif
                } else {
                    Button {
                        Task { await startCamera() }
                    } label: {
                        Label("Coba kamera lagi", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
                    .accessibilityIdentifier("scan-retry-camera")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LumaTheme.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
            .accessibilityIdentifier("scan-camera-status")
        }
    }

    // MARK: - Result

    @ViewBuilder
    private var result: some View {
        switch model.outcome {
        case .idle, .matched, .captured:
            EmptyView()

        case .added(let name, let quantityText, let unitLabel, let cartQuantityText, let cartLineCount):
            VStack(alignment: .leading, spacing: 10) {
                banner(
                    icon: "checkmark.circle.fill",
                    title: "Ditambahkan ke keranjang",
                    detail: ScanConfirmationCopy.addedDetail(
                        productName: name,
                        addedQuantity: quantityText,
                        unitLabel: unitLabel,
                        cartQuantity: cartQuantityText
                    ),
                    tint: LumaTheme.forest
                )
                .accessibilityIdentifier("scan-added-banner")

                if let onOpenCart {
                    Button {
                        source?.stop()
                        model.finish()
                        onOpenCart()
                    } label: {
                        Label(
                            ScanConfirmationCopy.openCartTitle(distinctLineCount: cartLineCount),
                            systemImage: "cart"
                        )
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(LumaTheme.forest)
                    .accessibilityIdentifier("scan-open-cart")
                }
            }

        case .unknown(let code):
            VStack(alignment: .leading, spacing: 8) {
                banner(
                    icon: "questionmark.circle.fill",
                    title: "Barcode belum terdaftar",
                    detail: "\(code) tidak cocok dengan produk mana pun.",
                    tint: LumaTheme.amber
                )
                .accessibilityIdentifier("scan-unknown-banner")

                Button {
                    onAddProduct(code)
                    close()
                } label: {
                    Label("Tambah produk", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("scan-unknown-add")

                Button("Scan lagi") { model.scanAgain() }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
                    .accessibilityIdentifier("scan-unknown-retry")
            }

        case .archived(let name):
            VStack(alignment: .leading, spacing: 8) {
                banner(
                    icon: "archivebox.fill",
                    title: "Produk arsip",
                    detail: "\(name) diarsipkan. Pulihkan dulu di tab Produk sebelum dijual.",
                    tint: LumaTheme.amber
                )
                .accessibilityIdentifier("scan-archived-banner")

                Button("Scan lagi") { model.scanAgain() }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
                    .accessibilityIdentifier("scan-archived-retry")
            }

        case .invalid(let message):
            banner(
                icon: "exclamationmark.triangle.fill",
                title: "Kode tidak dipakai",
                detail: message,
                tint: LumaTheme.amber
            )
            .accessibilityIdentifier("scan-invalid-banner")
        }
    }

    private func banner(
        icon: String,
        title: String,
        detail: String,
        tint: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Manual entry

    private var manualEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ketik kode")
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)

            TextField("Contoh: 0896123456789", text: $model.manualCode)
                .font(LumaTheme.body)
                .focused($manualFieldFocused)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { Task { await model.submitManualCode() } }
                .padding(12)
                .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .accessibilityIdentifier("scan-manual-input")

            if let waitMessage = model.waitMessage {
                Label(waitMessage, systemImage: "hourglass")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scan-manual-wait")
            }

            Button {
                manualFieldFocused = false
                Task { await model.submitManualCode() }
            } label: {
                Text("Gunakan kode")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(model.manualCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("scan-manual-submit")
        }
    }

    // MARK: - Camera lifecycle & announcements

    private func startCamera() async {
        guard scenePhase == .active else { return }
        guard status != .ready else { return }
        let created = source ?? BarcodeSourceFactory.make()
        source = created
        status = await created.start { codes in
            model.handleDetection(codes)
        }
    }

    private func close() {
        source?.stop()
        isTorchOn = false
        model.finish()
        dismiss()
    }

    private func announceOutcome(_ outcome: ScanModel.Outcome) {
        let spoken: String?
        switch outcome {
        case .added(let name, let qty, let unit, let cartQty, _):
            feedbackTrigger += 1
            spoken = "\(name) ditambah \(qty) \(unit). Di keranjang \(cartQty) \(unit)."
        case .unknown(let code):
            spoken = "Barcode \(code) belum terdaftar."
        case .archived(let name):
            spoken = "\(name) diarsipkan."
        case .invalid(let message):
            spoken = message
        case .idle, .matched, .captured:
            spoken = nil
        }
        #if os(iOS)
        if let spoken {
            UIAccessibility.post(notification: .announcement, argument: spoken)
        }
        #endif
    }
}

/// Four corner brackets forming a framed barcode reticle over the viewfinder.
private struct ScanReticleCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let arm: CGFloat = min(24, rect.width * 0.16, rect.height * 0.25)
        var path = Path()
        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        // Top-right
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        // Bottom-left
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        return path
    }
}
