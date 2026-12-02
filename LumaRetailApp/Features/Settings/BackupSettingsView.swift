import SwiftUI
import LumaStore
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// D24 Pengaturan · Data: manual `.lumabackup` export and restore via Files.
struct BackupSettingsView: View {
    @ObservedObject var model: BackupRestoreModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard

                actionsSection

                if let confirmation = model.confirmationMessage {
                    Label(confirmation, systemImage: "checkmark.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.forest)
                        .accessibilityIdentifier("settings-backup-confirmation")
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                        .accessibilityIdentifier("settings-backup-error")
                }

                privacyCard
            }
            .padding(16)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle("Data")
        #if canImport(UniformTypeIdentifiers)
        .fileExporter(
            isPresented: $model.isExporterPresented,
            document: model.exportedDocument,
            contentType: .lumaBackup,
            defaultFilename: model.exportedFilename
        ) { result in
            model.handleExportResult(result)
        }
        .onChange(of: model.isExporterPresented) { _, presented in
            if !presented {
                model.handleExporterDismissedWithoutCompletion()
            }
        }
        .fileImporter(
            isPresented: $model.isImporterPresented,
            allowedContentTypes: [.lumaBackup, .json, .data],
            allowsMultipleSelection: false
        ) { result in
            Task { await model.handleImportResult(result) }
        }
        #endif
        .sheet(isPresented: Binding(
            get: { model.stagedPreview != nil },
            set: { if !$0 { model.cancelRestore() } }
        )) {
            if let preview = model.stagedPreview {
                RestoreReviewSheet(
                    preview: preview,
                    hasExistingShop: true,
                    isRestoring: model.isRestoring,
                    onConfirm: { Task { await model.confirmRestore() } },
                    onCancel: { model.cancelRestore() }
                )
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "externaldrive.badge.timemachine")
                    .font(.title3)
                    .foregroundStyle(LumaTheme.forest)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cadangan manual (.lumabackup)")
                        .font(LumaTheme.body.weight(.semibold))
                        .foregroundStyle(LumaTheme.ink)
                    Text(lastExportText)
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                        .accessibilityIdentifier("settings-backup-last-date")
                }
            }
            Divider()
            Text("Ekspor menyertakan profil toko, produk, satuan, barcode, stok, transaksi, struk, dan nomor urut struk. Kredensial dan pairing printer tidak disertakan.")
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

    private var actionsSection: some View {
        VStack(spacing: 12) {
            Button {
                Task { await model.prepareExport(appVersion: AboutSettingsView.versionText) }
            } label: {
                if model.isExporting {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                } else {
                    Label("Buat file cadangan", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
            .disabled(model.isExporting || model.isInspecting || model.isRestoring)
            .accessibilityIdentifier("settings-backup-export")

            Button {
                model.clearMessages()
                model.isImporterPresented = true
            } label: {
                if model.isInspecting {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                } else {
                    Label("Pulihkan dari file", systemImage: "square.and.arrow.down")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(model.isExporting || model.isInspecting || model.isRestoring)
            .accessibilityIdentifier("settings-backup-restore")
        }
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Penyimpanan yang aman")
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            Text("File cadangan berisi data bisnis dan nomor telepon toko lokal bila diisi. Simpan hanya di folder Files atau iPhone lain yang Anda percaya. Tidak ada sinkronisasi cloud otomatis.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    private var lastExportText: String {
        if let lastExportedAt = model.lastExportedAt {
            return "Ekspor terakhir: \(ProductFormat.date(lastExportedAt))"
        }
        return "Belum pernah membuat file cadangan."
    }
}

/// D25 Tinjau pemulihan: shows store name, backup date, record counts, and
/// replacement consequence before the owner confirms replacing live data.
struct RestoreReviewSheet: View {
    let preview: StagedBackupPreview
    let hasExistingShop: Bool
    let isRestoring: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard

                    consequenceCard

                    actions
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Tinjau pemulihan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal", action: onCancel)
                        .disabled(isRestoring)
                        .accessibilityIdentifier("restore-cancel-toolbar")
                }
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            factRow(label: "Nama toko", value: preview.shopName)
                .accessibilityIdentifier("restore-preview-shop-name")
            factRow(label: "Tanggal cadangan", value: ProductFormat.date(preview.exportedAt))
                .accessibilityIdentifier("restore-preview-date")
            Divider()
            factRow(label: "Jumlah produk", value: "\(preview.productCount)")
                .accessibilityIdentifier("restore-preview-products")
            factRow(label: "Jumlah penjualan", value: "\(preview.saleCount)")
                .accessibilityIdentifier("restore-preview-sales")
            factRow(label: "Mutasi stok", value: "\(preview.stockMovementCount)")
                .accessibilityIdentifier("restore-preview-movements")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
    }

    private var consequenceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                hasExistingShop ? "Data toko saat ini akan diganti" : "Siap memulihkan toko",
                systemImage: "exclamationmark.triangle"
            )
            .font(LumaTheme.helper.weight(.semibold))
            .foregroundStyle(LumaTheme.amber)

            Text(
                hasExistingShop
                    ? "Semua produk, stok, transaksi, dan pengaturan di perangkat ini akan diganti dengan isi file cadangan ini. Data lama tetap utuh jika pemulihan dibatalkan atau gagal."
                    : "Data toko, produk, stok, dan transaksi dari cadangan ini akan dipasang ke perangkat ini."
            )
            .font(LumaTheme.helper)
            .foregroundStyle(LumaTheme.ink.opacity(0.75))

            Text("Persetujuan kirim nomor telepon tetap mati setelah pemulihan sampai Anda mengaktifkannya kembali. Pairing printer perlu disambungkan ulang.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button(action: onConfirm) {
                if isRestoring {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                } else {
                    Text(hasExistingShop ? "Ganti data dan pulihkan" : "Pulihkan data")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
            .disabled(isRestoring)
            .accessibilityIdentifier("restore-confirm-button")

            Button("Batal", action: onCancel)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                .buttonStyle(.bordered)
                .tint(LumaTheme.ink)
                .disabled(isRestoring)
                .accessibilityIdentifier("restore-cancel-button")
        }
    }

    private func factRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.65))
            Spacer(minLength: 8)
            Text(value)
                .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .multilineTextAlignment(.trailing)
        }
    }
}
