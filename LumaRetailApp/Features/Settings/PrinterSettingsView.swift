import SwiftUI
import LumaDomain

/// D23 Pengaturan · Printer 58 mm (`d23_printer_bluetooth_58_mm/code.html`
/// Glacier Blue):
/// - Circular back header with the Stitch `Printer 58 mm` title.
/// - Real `PrinterManager` states only: connected Deep Glacier hero with an
///   `Aktif` badge, scanning, Bluetooth-off / permission-denied warning,
///   failed error card, and idle/disconnected discovery card. No demo state
///   switcher and no manual status toggle.
/// - Real search, connect, disconnect, and 58 mm test print actions, with the
///   honest protocol-verification guidance and print outcome banner.
struct PrinterSettingsView: View {
    @ObservedObject var model: PrinterManager
    let shopName: String
    let headerText: String?
    let footerText: String?
    let sample: ReceiptTemplateSettingsModel.SampleReceipt
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsScreenHeader(
                title: "Printer 58 mm",
                backAccessibilityLabel: "Kembali ke Pengaturan",
                onBack: { dismiss() }
            )

            ScrollView {
                VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                    statusSection

                    actionsSection

                    if !model.discoveredPrinters.isEmpty {
                        discoveredList
                    }

                    if let outcome = model.lastPrintOutcome {
                        outcomeBanner(outcome)
                    }

                    guidanceCard
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, LumaTheme.gutterSM)
                .padding(.bottom, LumaTheme.gutterLG)
            }
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - Status

    @ViewBuilder
    private var statusSection: some View {
        switch model.connectionState {
        case .ready(let profile):
            connectedCard(profile)
                .accessibilityIdentifier("settings-printer-status")
        case .scanning:
            scanningCard
                .accessibilityIdentifier("settings-printer-status")
        case .bluetoothOff:
            warningCard(
                iconName: "exclamationmark.triangle",
                title: "Bluetooth mati",
                message: "Nyalakan Bluetooth di Pengaturan iPhone lalu coba cari lagi."
            )
            .accessibilityIdentifier("settings-printer-status")
        case .permissionDenied:
            warningCard(
                iconName: "exclamationmark.triangle",
                title: "Izin Bluetooth belum aktif",
                message: "Aktifkan izin Bluetooth untuk Luma Retail di Pengaturan iPhone agar bisa menghubungkan printer."
            )
            .accessibilityIdentifier("settings-printer-status")
        case .failed(let message):
            errorCard(message)
                .accessibilityIdentifier("settings-printer-status")
        default:
            idleCard
                .accessibilityIdentifier("settings-printer-status")
        }
    }

    /// Stitch connected hero: Deep Glacier card, printer tile, live profile,
    /// and a success `Aktif` badge.
    private func connectedCard(_ profile: PrinterProfile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "printer.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(LumaTheme.onPrimary)
                .frame(width: 48, height: 48)
                .background(
                    LumaTheme.onPrimary.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.onPrimary)
                    .lineLimit(1)
                Text("Bluetooth terhubung · Siap cetak")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.primaryContainer)
                Text(
                    profile.isProtocolVerified
                        ? "Protokol cetak terverifikasi."
                        : "Protokol cetak belum terverifikasi; perintah cetak ditahan."
                )
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.primaryContainer)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Text("Aktif")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSuccessContainer)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(LumaTheme.successContainer, in: Capsule())
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.primary,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
        )
    }

    private var scanningCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(LumaTheme.primary)
                .frame(width: 56, height: 56)
                .background(
                    LumaTheme.primaryContainer,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
                )

            Text("Mencari printer di sekitar…")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text("Pastikan printer thermal 58 mm menyala dan Bluetooth iPhone aktif.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glacierCard()
    }

    private var idleCard: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterSM) {
            HStack(spacing: 12) {
                Image(systemName: statusIcon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 44, height: 44)
                    .background(
                        LumaTheme.background,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text(statusDetail)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if case .connecting = model.connectionState {
                ProgressView()
                    .tint(LumaTheme.primary)
            }

            if let saved = model.lastSavedProfile {
                Text("Printer terakhir: \(saved.name). Sambungkan ulang sebelum mencetak.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
    }

    private func warningCard(iconName: String, title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LumaTheme.warning)
                .frame(width: 40, height: 40)
                .background(
                    LumaTheme.warning.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                Text(message)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.warningContainer,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
        )
    }

    private func errorCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LumaTheme.error)
                .frame(width: 40, height: 40)
                .background(
                    LumaTheme.error.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("Gagal menyambungkan printer")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.onErrorContainer)
                Text(message)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onErrorContainer)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Transaksi tetap tersimpan aman. Cek printer, lalu coba lagi.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onErrorContainer)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.errorContainer,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
        )
    }

    // MARK: - Actions

    private var actionsSection: some View {
        VStack(spacing: 10) {
            if model.connectionState.isScanning {
                Button {
                    model.stopScan()
                } label: {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(LumaTheme.primary)
                        Text("Hentikan pencarian")
                    }
                }
                .buttonStyle(GlacierSecondaryPillButtonStyle())
                .accessibilityIdentifier("settings-printer-stop-scan")
            } else if !model.isReady {
                Button {
                    model.startScan()
                } label: {
                    Label(scanButtonTitle, systemImage: "antenna.radiowaves.left.and.right")
                }
                .buttonStyle(GlacierPrimaryPillButtonStyle())
                .accessibilityIdentifier("settings-printer-scan")
            }

            if model.isReady {
                HStack(spacing: 12) {
                    Button {
                        let doc = ReceiptPrintConverter.fromTemplateSample(
                            shopName: shopName,
                            headerText: headerText,
                            footerText: footerText,
                            sample: sample
                        )
                        Task { await model.printSample(doc) }
                    } label: {
                        if model.isPrinting {
                            ProgressView()
                                .tint(LumaTheme.primary)
                        } else {
                            Label("Tes cetak struk", systemImage: "doc.text")
                        }
                    }
                    .buttonStyle(GlacierSecondaryPillButtonStyle())
                    .disabled(model.isPrinting)
                    .accessibilityIdentifier("settings-printer-test-print")

                    Button {
                        model.disconnect()
                    } label: {
                        Text("Putuskan")
                    }
                    .buttonStyle(GlacierSecondaryPillButtonStyle())
                    .disabled(model.isPrinting)
                    .accessibilityIdentifier("settings-printer-disconnect")
                }
            }
        }
    }

    // MARK: - Discovered list

    private var discoveredList: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterSM) {
            Text("Perangkat ditemukan")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .padding(.horizontal, 4)

            VStack(spacing: 8) {
                ForEach(model.discoveredPrinters) { printer in
                    Button {
                        model.connect(printer)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "printer")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(LumaTheme.primary)
                                .frame(width: 40, height: 40)
                                .background(
                                    LumaTheme.background,
                                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(printer.name)
                                    .font(LumaTheme.titleMD)
                                    .foregroundStyle(LumaTheme.navyInk)
                                Text(
                                    printer.profile.isProtocolVerified
                                        ? "Siap 58 mm"
                                        : "Protokol belum terverifikasi"
                                )
                                .font(LumaTheme.labelSM)
                                .foregroundStyle(LumaTheme.onSurfaceVariant)
                            }
                            Spacer(minLength: 8)
                            Text("Sambung")
                                .font(LumaTheme.labelMD)
                                .foregroundStyle(LumaTheme.primary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glacierCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-printer-device-\(printer.id.uuidString)")
                }
            }
        }
    }

    // MARK: - Print outcome & guidance

    private func outcomeBanner(_ outcome: PrintJobOutcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch outcome {
            case .confirmed(_, let message):
                Label(message, systemImage: "checkmark.circle")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onSuccessContainer)
            case .sentUnconfirmed(_, let message):
                Label(message, systemImage: "paperplane.circle")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.primary)
            case .failed(let message, let shouldCheckPaper):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onErrorContainer)
                if shouldCheckPaper {
                    Text("Periksa kertas dan daya printer sebelum mencoba ulang.")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onErrorContainer)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            outcomeBackground(outcome),
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
        )
        .accessibilityIdentifier("settings-printer-outcome")
    }

    private func outcomeBackground(_ outcome: PrintJobOutcome) -> Color {
        switch outcome {
        case .confirmed:
            return LumaTheme.successContainer
        case .sentUnconfirmed:
            return LumaTheme.primaryContainer
        case .failed:
            return LumaTheme.errorContainer
        }
    }

    private var guidanceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Model yang didukung")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)
            Text("Target V1 adalah printer thermal Bluetooth 58 mm. Belum ada model fisik yang terverifikasi pada perangkat iPhone, sehingga pencetakan nyata menunggu uji model pilot.")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
            Text("Penjualan dan riwayat transaksi tetap tersimpan lokal meskipun printer tidak tersambung atau gagal mencetak.")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
    }

    // MARK: - Copy helpers

    private var scanButtonTitle: String {
        switch model.connectionState {
        case .noDevicesFound, .disconnected, .failed, .bluetoothOff, .permissionDenied:
            return "Coba cari lagi"
        default:
            return "Cari printer"
        }
    }

    private var statusIcon: String {
        switch model.connectionState {
        case .bluetoothOff:
            return "exclamationmark.triangle"
        case .permissionDenied, .failed:
            return "exclamationmark.triangle"
        case .ready:
            return "checkmark.circle.fill"
        case .disconnected:
            return "bolt.slash"
        default:
            return "printer"
        }
    }

    private var statusColor: Color {
        switch model.connectionState {
        case .ready:
            return LumaTheme.success
        case .bluetoothOff, .permissionDenied, .disconnected, .failed:
            return LumaTheme.warning
        default:
            return LumaTheme.primary
        }
    }

    private var statusTitle: String {
        switch model.connectionState {
        case .bluetoothOff:
            return "Bluetooth mati"
        case .permissionDenied:
            return "Izin Bluetooth ditolak"
        case .idle:
            return "Belum tersambung"
        case .scanning:
            return "Mencari printer 58 mm…"
        case .noDevicesFound:
            return "Printer tidak ditemukan"
        case .connecting(let name):
            return "Menyambungkan \(name)…"
        case .ready(let profile):
            return "Siap · \(profile.name)"
        case .disconnected(let name, _):
            return "Terputus dari \(name)"
        case .failed:
            return "Gagal menyambungkan printer"
        }
    }

    private var statusDetail: String {
        switch model.connectionState {
        case .bluetoothOff:
            return "Nyalakan Bluetooth di Pengaturan iPhone lalu coba cari lagi."
        case .permissionDenied:
            return "Izinkan akses Bluetooth untuk Luma di Pengaturan iPhone agar bisa mencari printer."
        case .idle:
            return "Ketuk Cari printer saat printer 58 mm sudah menyala."
        case .scanning:
            return "Pastikan printer menyala dan dekat dengan iPhone."
        case .noDevicesFound:
            return "Tidak ada perangkat Bluetooth yang terdeteksi. Pastikan printer menyala lalu coba lagi."
        case .connecting:
            return "Menunggu respons dari perangkat…"
        case .ready:
            return "Koneksi Bluetooth aktif."
        case .disconnected(_, let reason):
            return reason ?? "Koneksi terputus. Sambungkan ulang atau coba lagi."
        case .failed(let message):
            return message
        }
    }
}
