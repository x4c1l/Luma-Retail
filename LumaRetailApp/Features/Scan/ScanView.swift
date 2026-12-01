import SwiftUI
import LumaDomain
import LumaStore

/// D12 Scan barcode: camera with an aiming frame, the explicit context label,
/// manual code entry, torch and zoom when the device offers them.
///
/// The camera stops when the view closes or the app leaves the foreground. If
/// the camera is denied or missing, the manual field keeps sales working.
struct ScanView: View {
    @StateObject private var model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var source: (any BarcodeSource)?
    @State private var status: BarcodeSourceStatus = .unavailable
    @State private var zoom: CGFloat = 1
    @State private var isTorchOn = false

    /// Opens D07 with the unknown code prefilled.
    private let onAddProduct: (String) -> Void
    /// Lookup mode: open the matched product.
    private let onOpenProduct: (UUID) -> Void
    /// Capture mode: fill the form field.
    private let onCaptured: (String) -> Void

    init(
        store: any BarcodeStore,
        mode: ScanMode,
        cart: CartModel? = nil,
        onAddProduct: @escaping (String) -> Void,
        onOpenProduct: @escaping (UUID) -> Void,
        onCaptured: @escaping (String) -> Void
    ) {
        _model = StateObject(
            wrappedValue: ScanModel(store: store, mode: mode, cart: cart)
        )
        self.onAddProduct = onAddProduct
        self.onOpenProduct = onOpenProduct
        self.onCaptured = onCaptured
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    preview

                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.modeTitle)
                            .font(LumaTheme.sectionTitle)
                            .foregroundStyle(LumaTheme.ink)
                        Text(model.modeHelper)
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    }

                    if let message = status.message {
                        Label(message, systemImage: "camera.fill")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                    }

                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                    }

                    result

                    manualEntry

                    if status == .ready,
                       (source?.supportsTorch == true || source?.supportsZoom == true) {
                        cameraControls
                    }
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Scan barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { close() }
                }
            }
        }
        .task { await startCamera() }
        .onDisappear {
            source?.stop()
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
    }

    // MARK: - Camera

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

            RoundedRectangle(cornerRadius: 12)
                .stroke(LumaTheme.paper, lineWidth: 3)
                .frame(width: 240, height: 140)
                .accessibilityHidden(true)

            if status == .ready {
                HStack(spacing: 6) {
                    Image(systemName: "barcode.viewfinder")
                    Text("Letakkan barcode di dalam bingkai")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(LumaTheme.paper)
                .padding(8)
                .background(.black.opacity(0.45), in: Capsule())
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(12)
            }
        }
        .frame(height: 300)
        .frame(maxWidth: .infinity)
        .background(Color.black, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .clipShape(RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pratinjau kamera scan barcode")
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 36))
                .foregroundStyle(LumaTheme.paper.opacity(0.7))
            Text("Kamera tidak aktif")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.paper.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var cameraControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if source?.supportsTorch == true {
                Button {
                    isTorchOn.toggle()
                    source?.setTorch(isTorchOn)
                } label: {
                    Label(
                        isTorchOn ? "Matikan senter" : "Nyalakan senter",
                        systemImage: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
            }

            if source?.supportsZoom == true, let maximum = source?.maxZoomFactor, maximum > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Zoom \(String(format: "%.1f", Double(zoom)))×")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    Slider(
                        value: Binding(
                            get: { Double(zoom) },
                            set: { value in
                                zoom = CGFloat(value)
                                source?.setZoom(factor: zoom)
                            }
                        ),
                        in: 1...Double(maximum)
                    )
                    .tint(LumaTheme.forest)
                }
            }
        }
    }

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
        model.finish()
        dismiss()
    }

    // MARK: - Result

    @ViewBuilder
    private var result: some View {
        switch model.outcome {
        case .idle, .matched, .captured:
            EmptyView()

        case .added(let name, let quantityText, let unitLabel):
            banner(
                icon: "checkmark.circle.fill",
                title: "Ditambahkan ke keranjang",
                detail: "\(name) +\(quantityText) \(unitLabel)",
                tint: LumaTheme.forest
            )

        case .unknown(let code):
            VStack(alignment: .leading, spacing: 8) {
                banner(
                    icon: "questionmark.circle.fill",
                    title: "Kode belum terdaftar",
                    detail: "\(code) tidak cocok dengan produk mana pun.",
                    tint: LumaTheme.amber
                )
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

                Button("Scan lagi") { model.scanAgain() }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
            }

        case .archived(let name):
            VStack(alignment: .leading, spacing: 8) {
                banner(
                    icon: "archivebox.fill",
                    title: "Produk arsip",
                    detail: "\(name) diarsipkan. Pulihkan dulu di tab Produk sebelum dijual.",
                    tint: LumaTheme.amber
                )
                Button("Scan lagi") { model.scanAgain() }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
            }

        case .invalid(let message):
            banner(
                icon: "exclamationmark.triangle.fill",
                title: "Kode tidak dipakai",
                detail: message,
                tint: LumaTheme.amber
            )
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
                Text(detail)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.75))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    // MARK: - Manual entry

    private var manualEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Atau ketik kode")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))

            TextField("Contoh: 0896123456789", text: $model.manualCode)
                .font(LumaTheme.body)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { Task { await model.submitManualCode() } }
                .padding(12)
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                        .stroke(LumaTheme.ink.opacity(0.15))
                )

            Button {
                Task { await model.submitManualCode() }
            } label: {
                Text("Gunakan kode")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(model.manualCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
