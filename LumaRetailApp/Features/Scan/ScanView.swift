import SwiftUI
import LumaDomain
import LumaStore
#if os(iOS)
import UIKit
#endif

/// D12 · Scanner (`d12_scanner/code.html` Glacier Blue):
/// - Top dark `navyInk` camera viewfinder with `< Scan` close control, `Jual / Cari / Isi`
///   context badge, Glacier Blue aiming reticle (`#1579E6` border + `#5BAFF9` highlights),
///   anti-duplication status caption, and 4 circular controls (`Scanner`, `Ketik kode`,
///   `Lampu`, `Zoom`).
/// - Bottom crisp white `surface` sheet (`rounded-t-xl`) hosting live scan outcome cards
///   (`Cocok (+1)` with `Batal` undo, `Kode belum terdaftar`, `Produk arsip`, `Kode tidak dipakai`),
///   camera-denied / unavailable fallback guidance, always-accessible manual barcode entry,
///   and the sticky `Lihat keranjang` dock in `.sale` mode.
///
/// The camera stops when the view closes or the app leaves the foreground. Each successful
/// `.sale` addition plays one scanner beep (via `ScanModel`) and stays open for consecutive scans.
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
    /// Guards against two overlapping `start()` calls (appear, scene-phase
    /// resume) from handing the source two different sessions.
    @State private var isStarting = false
    /// Set as soon as the scan screen is closing or handing over to the cart.
    /// A `start()` that finishes after this must not reopen the camera.
    @State private var isClosing = false
    /// Shared by `Tutup`, `Lihat keranjang`, and `Tambah produk`: the first tap
    /// claims the screen's one navigation, every later tap on any of them is
    /// ignored, and the hand-over only happens after an accepted cart write.
    @State private var navigationGate = ScanNavigationGate()

    /// Opens D07 with the unknown code prefilled.
    private let onAddProduct: (String) -> Void
    /// Lookup mode: open the matched product.
    private let onOpenProduct: (UUID) -> Void
    /// Capture mode: fill the form field.
    private let onCaptured: (String) -> Void
    /// Sale mode: open or return to the active cart from the bottom dock.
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
        VStack(spacing: 0) {
            darkViewfinder

            bottomSheet
                .environment(\.colorScheme, .light)
        }
        .background(LumaTheme.navyInk.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.success, trigger: model.successBeepCount)
        // Beranda and Keranjang present D12 as a sheet. While an accepted cart
        // write is running, or a hand-over is waiting for it, a swipe-down would
        // close the sheet before that write and its one beep agree, so it is
        // disabled here (in the sheet's own content) and normal when idle.
        .interactiveDismissDisabled(model.isCommitting || navigationGate.isNavigating)
        .task {
            await model.loadCartIfNeeded()
            await startCamera()
        }
        .onDisappear {
            endScanSession()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await startCamera() }
            case .inactive, .background:
                // Interrupt the camera without ending the scan session: the codes
                // still blocked stay blocked when the camera comes back, so a
                // background pause is never mistaken for the barcode leaving.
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
                close()
            case .captured(let code):
                onCaptured(code)
                close()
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

    // MARK: - Top Dark Camera Viewfinder (`d12_scanner/code.html:107-156`)

    private var darkViewfinder: some View {
        ZStack {
            #if os(iOS)
            if status == .ready, let avSource = source as? AVFoundationBarcodeSource {
                BarcodeCameraPreview(source: avSource)
                    .overlay(
                        LinearGradient(
                            stops: [
                                .init(color: LumaTheme.navyInk.opacity(0.76), location: 0.0),
                                .init(color: LumaTheme.navyInk.opacity(0.18), location: 0.36),
                                .init(color: LumaTheme.navyInk.opacity(0.22), location: 0.66),
                                .init(color: LumaTheme.navyInk.opacity(0.84), location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else {
                LumaTheme.navyInk
            }
            #else
            LumaTheme.navyInk
            #endif

            VStack(spacing: 14) {
                viewfinderHeader

                reticleFrame

                circularControlBar
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
        .clipped()
    }

    private var viewfinderHeader: some View {
        HStack(spacing: 8) {
            Button {
                manualFieldFocused = false
                close()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Scan")
                        .font(LumaTheme.headlineMD)
                }
                .foregroundStyle(LumaTheme.onPrimary)
                .padding(.trailing, 12)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tutup Scan")
            .accessibilityIdentifier("scan-close")

            Spacer(minLength: 4)

            modeIndicatorPill

            if manualFieldFocused {
                GlacierKeyboardDoneButton(accessibilityIdentifier: "scan-manual-done") {
                    manualFieldFocused = false
                }
            }
        }
    }

    /// Non-interactive context badge styled after Stitch `d12_scanner/code.html:115-119`,
    /// preserving `scan-mode-title` with `model.modeTitle` (`"Scan untuk jual"`, etc.) for
    /// VoiceOver and XCUITest without rendering dead-tap mode buttons.
    private var modeIndicatorPill: some View {
        HStack(spacing: 4) {
            ForEach(ScanMode.allCases, id: \.self) { candidate in
                let isCurrent = candidate == model.mode
                Text(candidate.shortLabel)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(isCurrent ? LumaTheme.navyInk : LumaTheme.primaryContainer)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
                    .background {
                        if isCurrent {
                            Capsule()
                                .fill(LumaTheme.surface)
                        }
                    }
            }
        }
        .padding(4)
        .background(LumaTheme.onPrimary.opacity(0.10), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.modeTitle)
        .accessibilityValue(model.modeHelper)
        .accessibilityIdentifier("scan-mode-title")
    }

    private var reticleFrame: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
                    .fill(LumaTheme.glacierHighlight.opacity(status == .ready ? 0.08 : 0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
                            .stroke(
                                status == .ready
                                    ? LumaTheme.glacierActive
                                    : LumaTheme.glacierActive.opacity(0.55),
                                lineWidth: 2
                            )
                    )

                ScanReticleCorners()
                    .stroke(
                        status == .ready
                            ? LumaTheme.glacierHighlight
                            : LumaTheme.glacierHighlight.opacity(0.55),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                    )
                    .padding(10)
                    .accessibilityHidden(true)

                reticleCenterContent
            }
            .frame(width: 240, height: 144)

            Text(model.isWorking ? "Memeriksa kode…" : model.reticleHint)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.primaryContainer)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pratinjau kamera scan barcode, \(statusPillText)")
        .accessibilityIdentifier("scan-preview")
    }

    @ViewBuilder
    private var reticleCenterContent: some View {
        if status == .ready {
            VStack {
                Spacer(minLength: 0)
                if let code = model.lastDetectedCode {
                    Text(code)
                        .font(LumaTheme.monoReceipt.monospacedDigit())
                        .foregroundStyle(LumaTheme.onPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(LumaTheme.navyInk.opacity(0.75), in: Capsule())
                        .padding(.bottom, 12)
                } else {
                    Text("Letakkan barcode di dalam bingkai")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(LumaTheme.navyInk.opacity(0.72), in: Capsule())
                        .padding(.bottom, 12)
                }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: statusIcon)
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(LumaTheme.glacierHighlight)
                if let code = model.lastDetectedCode {
                    Text(code)
                        .font(LumaTheme.monoReceipt.monospacedDigit())
                        .foregroundStyle(LumaTheme.onPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 12)
                } else {
                    Text(statusPillText)
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.onPrimary.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
            }
        }
    }

    /// Four circular controls matching Stitch `d12_scanner/code.html:132-155`:
    /// `Scanner`, `Ketik kode`, `Lampu`, `Zoom`.
    private var circularControlBar: some View {
        HStack(spacing: 8) {
            circularControlButton(
                title: "Scanner",
                icon: "barcode.viewfinder",
                isActive: !manualFieldFocused && model.outcome == .idle,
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
                title: "Lampu",
                icon: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                isActive: isTorchOn,
                isEnabled: canToggleTorch,
                accessibilityLabel: canToggleTorch
                    ? (isTorchOn ? "Matikan lampu" : "Nyalakan lampu")
                    : "Lampu tidak tersedia",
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
                                ? LumaTheme.glacierActive
                                : LumaTheme.onPrimary.opacity(isEnabled ? 0.15 : 0.08)
                        )
                        .frame(width: 48, height: 48)

                    if let textBadge {
                        Text(textBadge)
                            .font(LumaTheme.labelMD.monospacedDigit())
                            .foregroundStyle(LumaTheme.onPrimary.opacity(isEnabled ? 1 : 0.42))
                    } else if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(LumaTheme.onPrimary.opacity(isEnabled ? 1 : 0.42))
                    }
                }
                Text(title)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onPrimary.opacity(isEnabled ? 0.96 : 0.45))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            .contentShape(Rectangle())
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

    // MARK: - Bottom White Sheet (`d12_scanner/code.html:159-227`)

    private var bottomSheet: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    resultSection

                    cameraFallbackCard

                    if let errorMessage = standaloneErrorMessage {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(LumaTheme.warning)
                            Text(errorMessage)
                                .font(LumaTheme.bodyMD)
                                .foregroundStyle(LumaTheme.onWarningContainer)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            LumaTheme.warningContainer,
                            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                        )
                    }

                    manualEntrySection
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 16)
                .padding(.bottom, 16)
            }

            if let onOpenCart, !manualFieldFocused {
                stickyCartDock(onOpenCart: onOpenCart)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: LumaTheme.radiusXL,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: LumaTheme.radiusXL,
                style: .continuous
            )
            .fill(LumaTheme.surface)
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private var standaloneErrorMessage: String? {
        guard let message = model.errorMessage else { return nil }
        if case .invalid(let invalidText) = model.outcome, invalidText == message {
            return nil
        }
        return message
    }

    // MARK: - Result States (`#scan-match`, `#scan-unknown`, archived, invalid)

    @ViewBuilder
    private var resultSection: some View {
        switch model.outcome {
        case .idle, .matched, .captured:
            EmptyView()

        case .added(let name, let quantityText, let unitLabel, let cartQuantityText, _, let record):
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(LumaTheme.glacierActive)
                            .frame(width: 36, height: 36)
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(LumaTheme.onPrimary)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            ScanConfirmationCopy.addedTitle(
                                productName: name,
                                addedQuantity: quantityText,
                                unitLabel: unitLabel
                            )
                        )
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .fixedSize(horizontal: false, vertical: true)

                        Text(
                            addedSubtitleText(
                                record: record,
                                addedQuantity: quantityText,
                                cartQuantity: cartQuantityText,
                                unitLabel: unitLabel,
                                productName: name
                            )
                        )
                        .font(LumaTheme.bodyMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("scan-added-banner")

                Spacer(minLength: 4)

                Button {
                    Task { await model.undoLastAdded() }
                } label: {
                    Text("Batal")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.primary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: LumaTheme.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Batalkan penambahan \(name)")
                .accessibilityIdentifier("scan-added-undo")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard(
                background: LumaTheme.glacierHighlight.opacity(0.20),
                borderColor: LumaTheme.glacierActive,
                lineWidth: 1,
                radius: LumaTheme.radiusLG
            )

        case .unknown(let code):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    warningIconBox(systemName: "questionmark")

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Kode belum terdaftar")
                            .font(LumaTheme.titleMD)
                            .foregroundStyle(LumaTheme.navyInk)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(code)
                            .font(LumaTheme.monoReceipt.monospacedDigit())
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("scan-unknown-banner")

                HStack(spacing: 8) {
                    Button {
                        model.scanAgain()
                    } label: {
                        Text("Scan lagi")
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(LumaTheme.onPrimaryContainer)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                            .padding(.horizontal, 12)
                            .background(LumaTheme.primaryContainer, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scan-unknown-retry")

                    Button {
                        manualFieldFocused = false
                        navigateAfterCommit {
                            onAddProduct(code)
                            dismiss()
                        }
                    } label: {
                        Text("Tambah produk")
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(LumaTheme.onPrimary)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                            .padding(.horizontal, 12)
                            .background(LumaTheme.primary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scan-unknown-add")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard(
                background: LumaTheme.background,
                borderColor: LumaTheme.outlineVariant,
                lineWidth: 1,
                radius: LumaTheme.radiusLG
            )

        case .archived(let name):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    warningIconBox(systemName: "archivebox.fill")

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Produk arsip")
                            .font(LumaTheme.titleMD)
                            .foregroundStyle(LumaTheme.navyInk)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("\(name) diarsipkan. Pulihkan dulu di tab Produk sebelum dijual.")
                            .font(LumaTheme.bodyMD)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("scan-archived-banner")

                Button {
                    model.scanAgain()
                } label: {
                    Text("Scan lagi")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.onPrimaryContainer)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                        .padding(.horizontal, 16)
                        .background(LumaTheme.primaryContainer, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("scan-archived-retry")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard(
                background: LumaTheme.background,
                borderColor: LumaTheme.outlineVariant,
                lineWidth: 1,
                radius: LumaTheme.radiusLG
            )

        case .invalid(let message):
            HStack(alignment: .top, spacing: 12) {
                warningIconBox(systemName: "exclamationmark.triangle.fill")

                VStack(alignment: .leading, spacing: 3) {
                    Text("Kode tidak dipakai")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(message)
                        .font(LumaTheme.bodyMD)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard(
                background: LumaTheme.background,
                borderColor: LumaTheme.outlineVariant,
                lineWidth: 1,
                radius: LumaTheme.radiusLG
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("scan-invalid-banner")
        }
    }

    private func addedSubtitleText(
        record: ScanAddedRecord?,
        addedQuantity: String,
        cartQuantity: String,
        unitLabel: String,
        productName: String
    ) -> String {
        if let record {
            return ScanConfirmationCopy.addedSubtitle(
                unitPrice: record.unitPrice,
                cartQuantity: cartQuantity,
                unitLabel: unitLabel
            )
        }
        return ScanConfirmationCopy.addedDetail(
            productName: productName,
            addedQuantity: addedQuantity,
            unitLabel: unitLabel,
            cartQuantity: cartQuantity
        )
    }

    private func warningIconBox(systemName: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                .fill(LumaTheme.warningContainer)
                .frame(width: 40, height: 40)
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.warning)
        }
    }

    // MARK: - Camera Permission Denied & Unavailable Fallback (`#scan-denied`)

    @ViewBuilder
    private var cameraFallbackCard: some View {
        switch status {
        case .ready:
            EmptyView()

        case .denied:
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    warningIconBox(systemName: "video.slash.fill")

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Izin kamera ditolak")
                            .font(LumaTheme.titleMD)
                            .foregroundStyle(LumaTheme.navyInk)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(model.deniedDetail)
                            .font(LumaTheme.bodyMD)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    Button {
                        manualFieldFocused = true
                    } label: {
                        Text("Ketik barcode manual")
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(LumaTheme.onPrimary)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                            .padding(.horizontal, 12)
                            .background(LumaTheme.primary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scan-focus-manual")

                    #if os(iOS)
                    Button {
                        if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                            openURL(settingsURL)
                        }
                    } label: {
                        Text("Buka Pengaturan")
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(LumaTheme.onPrimaryContainer)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                            .padding(.horizontal, 12)
                            .background(LumaTheme.primaryContainer, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scan-open-settings")
                    #endif
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard(
                background: LumaTheme.background,
                borderColor: LumaTheme.outlineVariant,
                lineWidth: 1,
                radius: LumaTheme.radiusLG
            )
            .accessibilityIdentifier("scan-camera-status")

        case .unavailable, .failed:
            if let message = status.message {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        warningIconBox(systemName: "video.slash.fill")

                        Text(message)
                            .font(LumaTheme.bodyMD)
                            .foregroundStyle(LumaTheme.navyInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }

                    Button {
                        Task { await startCamera() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                            Text("Coba kamera lagi")
                        }
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.onPrimaryContainer)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                        .padding(.horizontal, 16)
                        .background(LumaTheme.primaryContainer, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scan-retry-camera")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glacierCard(
                    background: LumaTheme.background,
                    borderColor: LumaTheme.outlineVariant,
                    lineWidth: 1,
                    radius: LumaTheme.radiusLG
                )
                .accessibilityIdentifier("scan-camera-status")
            }
        }
    }

    // MARK: - Manual Barcode Entry (`#scan-manual`, `d12_scanner/code.html:199-203`)

    private var manualEntrySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ketik kode")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)

            TextField("Ketik nomor barcode", text: $model.manualCode)
                .font(.system(.callout, design: .monospaced).monospacedDigit())
                .foregroundStyle(LumaTheme.navyInk)
                .focused($manualFieldFocused)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit {
                    Task { await model.submitManualCode() }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 48)
                .glacierCard(
                    background: LumaTheme.background,
                    borderColor: manualFieldFocused ? LumaTheme.glacierActive : LumaTheme.outline,
                    lineWidth: manualFieldFocused ? 1.5 : 1,
                    radius: LumaTheme.radiusLG
                )
                .accessibilityLabel("Ketik nomor barcode")
                .accessibilityIdentifier("scan-manual-input")

            if let waitMessage = model.waitMessage {
                Label(waitMessage, systemImage: "hourglass")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scan-manual-wait")
            }

            Button {
                manualFieldFocused = false
                Task { await model.submitManualCode() }
            } label: {
                Text(model.manualSubmitTitle)
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 48))
            .disabled(model.manualCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("scan-manual-submit")
        }
    }

    // MARK: - Sticky Cart CTA (`d12_scanner/code.html:219-226`)

    private func stickyCartDock(onOpenCart: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)

            Button {
                manualFieldFocused = false
                navigateAfterCommit { onOpenCart() }
            } label: {
                HStack(spacing: 10) {
                    Text(ScanConfirmationCopy.cartItemBadge(distinctLineCount: model.cartLineCount))
                        .font(LumaTheme.labelMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.onPrimaryContainer)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(LumaTheme.primaryContainer, in: Capsule())

                    Text("Lihat keranjang")
                        .font(LumaTheme.labelLG)
                        .foregroundStyle(LumaTheme.onPrimary)

                    Spacer(minLength: 8)

                    Text(MoneyDisplay.rupiah(model.cartTotal))
                        .font(LumaTheme.titleMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.onPrimary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.primaryPillHeight)
                .background(LumaTheme.primary, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "Lihat keranjang, \(ScanConfirmationCopy.cartItemBadge(distinctLineCount: model.cartLineCount)), total \(MoneyDisplay.rupiah(model.cartTotal))"
            )
            .accessibilityIdentifier("scan-open-cart")
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
        .background(LumaTheme.surface)
    }

    // MARK: - Camera lifecycle & announcements

    private func startCamera() async {
        guard scenePhase == .active, !isClosing, status != .ready, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        let session = model.sessionToken
        let created = source ?? BarcodeSourceFactory.make()
        source = created
        let started = await created.start(
            onDetect: { cameraSession, codes in
                guard created.currentSession == cameraSession else { return }
                model.handleDetection(codes, session: session)
            },
            onPresence: { cameraSession, probe in
                guard created.currentSession == cameraSession else { return }
                model.observePresence(probe, session: session)
            }
        )
        // A stop (screen closing, app inactive) while awaiting the start makes
        // the returned status stale: the camera stays off and the screen keeps
        // its closed state.
        guard !isClosing, scenePhase == .active, created.currentSession == started.session else {
            created.stop()
            status = .unavailable
            return
        }
        status = started.status
    }

    private func close() {
        navigateAfterCommit { dismiss() }
    }

    /// Ends this scan session before handing control elsewhere (closing the
    /// screen, opening the cart, adding a product): first the camera's handlers
    /// and token are dropped, then the flow's pending results and dedupe state
    /// are invalidated. A frame that was already queued cannot act afterwards.
    ///
    /// A read that has not reached its cart write is cancelled here with no
    /// write at all.
    private func endScanSession() {
        isClosing = true
        source?.stop()
        isTorchOn = false
        status = .unavailable
        model.finish()
    }

    /// The one way out of this screen for `Tutup`, `Lihat keranjang`, and
    /// `Tambah produk`: claim the screen's single hand-over, end the session,
    /// then run `action` only after a sale write that was already accepted has
    /// settled, so the next screen shows the committed cart and the add's one
    /// beep has already played.
    ///
    /// The claim is taken synchronously in the button action, before any task is
    /// created, so two taps in the same run loop cannot both queue a hand-over
    /// and race on which one wins. Every later tap, on the same button or on
    /// another one, returns without work. A write that fails or is cancelled
    /// settles the wait like any other, so the screen can never stay stuck.
    private func navigateAfterCommit(_ action: @escaping () -> Void) {
        guard navigationGate.claim() else { return }
        endScanSession()
        Task {
            await model.finishAndWait()
            action()
        }
    }

    private func announceOutcome(_ outcome: ScanModel.Outcome) {
        let spoken: String?
        switch outcome {
        case .added(let name, let qty, let unit, let cartQty, _, _):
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

/// Four corner brackets forming a framed barcode reticle inside the Glacier Blue aiming box.
private struct ScanReticleCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let arm: CGFloat = min(22, rect.width * 0.16, rect.height * 0.25)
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
