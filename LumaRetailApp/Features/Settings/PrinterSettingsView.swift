import SwiftUI
import LumaDomain

/// D23 Pengaturan · Printer: 58 mm Bluetooth printer discovery, connection
/// status, supported-model guidance, and test print.
struct PrinterSettingsView: View {
    @ObservedObject var model: PrinterManager
    let shopName: String
    let headerText: String?
    let footerText: String?
    let sample: ReceiptTemplateSettingsModel.SampleReceipt

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard

                actionsSection

                if !model.discoveredPrinters.isEmpty {
                    discoveredList
                }

                if let outcome = model.lastPrintOutcome {
                    outcomeBanner(outcome)
                }

                guidanceCard
            }
            .padding(16)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle("Printer")
    }

    // MARK: - Status

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: statusIcon)
                    .font(.title3)
                    .foregroundStyle(statusColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(LumaTheme.body.weight(.semibold))
                        .foregroundStyle(LumaTheme.ink)
                    Text(statusDetail)
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.75))
                }
            }

            if let profile = model.connectionState.readyProfile {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Lebar kertas: \(profile.paperWidthMillimeters) mm (\(profile.characterColumns) kolom)")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.75))
                    Text(
                        profile.isProtocolVerified
                            ? "Protokol cetak terverifikasi."
                            : "Model/protokol cetak fisik belum terverifikasi. Perintah cetak ditahan sampai profil diverifikasi."
                    )
                    .font(LumaTheme.helper)
                    .foregroundStyle(profile.isProtocolVerified ? LumaTheme.forest : LumaTheme.amber)
                }
            } else if let saved = model.lastSavedProfile {
                Divider()
                Text("Printer terakhir: \(saved.name). Sambungkan ulang sebelum mencetak.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.65))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
        .accessibilityIdentifier("settings-printer-status")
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
                        Text("Hentikan pencarian")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("settings-printer-stop-scan")
            } else {
                Button {
                    model.startScan()
                } label: {
                    Label(scanButtonTitle, systemImage: "dot.radiowaves.left.and.right")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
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
                                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                        } else {
                            Label("Tes cetak 58 mm", systemImage: "printer")
                                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
                    .disabled(model.isPrinting)
                    .accessibilityIdentifier("settings-printer-test-print")

                    Button {
                        model.disconnect()
                    } label: {
                        Text("Putuskan")
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.amber)
                    .disabled(model.isPrinting)
                    .accessibilityIdentifier("settings-printer-disconnect")
                }
            }
        }
    }

    // MARK: - Discovered list

    private var discoveredList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Perangkat ditemukan")
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.75))

            VStack(spacing: 8) {
                ForEach(model.discoveredPrinters) { printer in
                    Button {
                        model.connect(printer)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(printer.name)
                                    .font(LumaTheme.body.weight(.semibold))
                                    .foregroundStyle(LumaTheme.ink)
                                Text(
                                    printer.profile.isProtocolVerified
                                        ? "Siap 58 mm"
                                        : "Protokol belum terverifikasi"
                                )
                                .font(LumaTheme.helper)
                                .foregroundStyle(LumaTheme.ink.opacity(0.65))
                            }
                            Spacer(minLength: 8)
                            Text("Sambung")
                                .font(LumaTheme.helper.weight(.semibold))
                                .foregroundStyle(LumaTheme.forest)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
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
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.forest)
            case .sentUnconfirmed(_, let message):
                Label(message, systemImage: "paperplane.circle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.forest)
            case .failed(let message, let shouldCheckPaper):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                if shouldCheckPaper {
                    Text("Periksa kertas dan daya printer sebelum mencoba ulang.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("settings-printer-outcome")
    }

    private var guidanceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Model yang didukung")
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            Text("Target V1 adalah printer thermal Bluetooth 58 mm. Belum ada model fisik yang terverifikasi pada perangkat iPhone, sehingga pencetakan nyata menunggu uji model pilot.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
            Text("Penjualan dan riwayat transaksi tetap tersimpan lokal meskipun printer tidak tersambung atau gagal mencetak.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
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
            return "bluetooth"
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
            return LumaTheme.forest
        case .bluetoothOff, .permissionDenied, .disconnected, .failed:
            return LumaTheme.amber
        default:
            return LumaTheme.ink.opacity(0.7)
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
