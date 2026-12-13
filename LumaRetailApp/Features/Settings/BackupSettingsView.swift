import SwiftUI
import LumaStore
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// D24 Pengaturan · Data (`d24_ekspor_pilih_cadangan/code.html` Glacier Blue):
/// - Sub-screen header with the circular back button and `Cadangan Data` title.
/// - Deep Glacier export hero: offline tile, the local-data summary that
///   names the shop, the white `Ekspor cadangan sekarang` pill, and the honest
///   last-export line.
/// - White restore card with a tonal restore tile that opens the Files
///   importer, plus one helper line about what the file never carries.
/// - Real `fileExporter` / `fileImporter` results only; cancelling never writes
///   or replaces local data.
struct BackupSettingsView: View {
    @ObservedObject var model: BackupRestoreModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsScreenHeader(
                title: "Cadangan Data",
                backAccessibilityLabel: "Kembali ke Pengaturan",
                onBack: { dismiss() }
            )

            ScrollView {
                VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                    exportHeroCard

                    restoreCard

                    messages

                    Text("Kredensial dan pairing printer tidak disertakan. Tidak ada sinkronisasi cloud otomatis; simpan file hanya di folder Files atau iPhone yang Anda percaya.")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, LumaTheme.gutterSM)
                .padding(.bottom, LumaTheme.gutterLG)
            }
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.refreshLocalDataSummary() }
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
                    filename: model.stagedBackupFilename,
                    hasExistingShop: true,
                    isRestoring: model.isRestoring,
                    onConfirm: { Task { await model.confirmRestore() } },
                    onCancel: { model.cancelRestore() }
                )
            }
        }
    }

    // MARK: - Export hero (Stitch `bg-primary` card)

    private var exportHeroCard: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(LumaTheme.onPrimary)
                .frame(width: 48, height: 48)
                .background(
                    LumaTheme.onPrimary.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 6) {
                Text("Simpan salinan ke Files iPhone")
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(LumaTheme.onPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(localSummaryText)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.primaryContainer)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-backup-summary")
            }

            Button {
                Task { await model.prepareExport(appVersion: AboutSettingsView.versionText) }
            } label: {
                if model.isExporting {
                    ProgressView()
                        .tint(LumaTheme.navyInk)
                } else {
                    Label("Ekspor cadangan sekarang", systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(
                GlacierPrimaryPillButtonStyle(
                    backgroundColor: LumaTheme.surface,
                    foregroundColor: LumaTheme.navyInk,
                    minHeight: 48
                )
            )
            .disabled(model.isExporting || model.isInspecting || model.isRestoring)
            .accessibilityIdentifier("settings-backup-export")

            Text(lastExportText)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.primaryContainer)
                .frame(maxWidth: .infinity, alignment: .center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings-backup-last-date")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.primary,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
        )
    }

    // MARK: - Restore card (Stitch white card + tonal tile)

    private var restoreCard: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterSM) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 40, height: 40)
                    .background(
                        LumaTheme.primaryContainer,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("Pulihkan dari file cadangan")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text("Pilih file .lumabackup dari aplikasi Files.")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            Button {
                model.clearMessages()
                model.isImporterPresented = true
            } label: {
                if model.isInspecting {
                    ProgressView()
                        .tint(LumaTheme.onPrimaryContainer)
                } else {
                    Label("Pilih file cadangan", systemImage: "folder")
                }
            }
            .buttonStyle(
                GlacierPrimaryPillButtonStyle(
                    backgroundColor: LumaTheme.primaryContainer,
                    foregroundColor: LumaTheme.onPrimaryContainer,
                    minHeight: 48
                )
            )
            .disabled(model.isExporting || model.isInspecting || model.isRestoring)
            .accessibilityIdentifier("settings-backup-restore")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
    }

    // MARK: - Status & error

    @ViewBuilder
    private var messages: some View {
        if let confirmation = model.confirmationMessage {
            Label(confirmation, systemImage: "checkmark.circle")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.success)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings-backup-confirmation")
        }

        if let errorMessage = model.errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings-backup-error")
        }
    }

    private var localSummaryText: String {
        let subject = model.localShopName ?? "toko"
        return "Semua produk, stok, dan transaksi \(subject) tersimpan lokal. Cadangkan berkala agar aman saat ganti iPhone."
    }

    private var lastExportText: String {
        if let lastExportedAt = model.lastExportedAt {
            return "Cadangan terakhir: \(ProductFormat.date(lastExportedAt))"
        }
        return "Belum pernah membuat file cadangan."
    }
}

/// D25 Tinjau pemulihan (`d25_pratinjau_konfirmasi_pemulihan/code.html`
/// Glacier Blue): file summary, real record counts, explicit replacement
/// warning, and the confirm/cancel decision. The sheet never changes data until
/// the owner confirms, and a corrupt file never opens it at all.
struct RestoreReviewSheet: View {
    let preview: StagedBackupPreview
    var filename: String? = nil
    let hasExistingShop: Bool
    let isRestoring: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                    fileCard

                    warningCard

                    if hasExistingShop {
                        Text("Persetujuan kirim nomor telepon tetap mati setelah pemulihan sampai Anda mengaktifkannya kembali. Pairing printer perlu disambungkan ulang.")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, LumaTheme.gutterSM)
                .padding(.bottom, LumaTheme.gutterLG)
            }
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            GlacierCircleBackButton(accessibilityLabel: "Batal", action: onCancel)
                .disabled(isRestoring)
                .accessibilityIdentifier("restore-cancel-toolbar")

            Spacer(minLength: 4)

            Text("Pulihkan Data")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 4)

            Color.clear
                .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: - File summary

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 40, height: 40)
                    .background(
                        LumaTheme.primaryContainer,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.shopName)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .lineLimit(1)
                        .accessibilityIdentifier("restore-preview-shop-name")
                    Text("Dibuat \(ProductFormat.date(preview.exportedAt))")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .accessibilityIdentifier("restore-preview-date")
                    if let filename, !filename.isEmpty {
                        Text(filename)
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .accessibilityIdentifier("restore-preview-filename")
                    }
                }

                Spacer(minLength: 0)
            }

            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)

            countsGrid

            Text("File .lumabackup ini sudah dibaca dan lolos pemeriksaan. Data di dalamnya siap dipasang ke iPhone ini.")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
    }

    private var countsGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: LumaTheme.gutterSM), GridItem(.flexible(), spacing: LumaTheme.gutterSM)],
            spacing: LumaTheme.gutterSM
        ) {
            countTile(label: "Produk", value: "\(preview.productCount)")
                .accessibilityIdentifier("restore-preview-products")
            countTile(label: "Transaksi", value: "\(preview.saleCount)")
                .accessibilityIdentifier("restore-preview-sales")
            countTile(label: "Mutasi stok", value: "\(preview.stockMovementCount)")
                .accessibilityIdentifier("restore-preview-movements")
        }
    }

    private func countTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Text(value)
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .monospacedDigit()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.background,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
        )
    }

    // MARK: - Replacement warning

    private var warningCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.warning)
                .frame(width: 40, height: 40)
                .background(
                    LumaTheme.warning.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(hasExistingShop ? "Data yang ada di iPhone ini akan diganti" : "Siap memulihkan toko")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                    .fixedSize(horizontal: false, vertical: true)
                Text(
                    hasExistingShop
                        ? "Semua produk, stok, transaksi, dan pengaturan di perangkat ini akan diganti dengan isi file cadangan ini. Data lama tetap utuh jika pemulihan dibatalkan atau gagal."
                        : "Data toko, produk, stok, dan transaksi dari cadangan ini akan dipasang ke perangkat ini."
                )
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onWarningContainer)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.warningContainer,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
        )
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 10) {
            Button(action: onConfirm) {
                if isRestoring {
                    ProgressView()
                        .tint(LumaTheme.onPrimary)
                } else {
                    Text(hasExistingShop ? "Ganti data & pulihkan" : "Pulihkan data")
                }
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .disabled(isRestoring)
            .accessibilityIdentifier("restore-confirm-button")

            Button("Batal", action: onCancel)
                .buttonStyle(
                    GlacierSecondaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget)
                )
                .disabled(isRestoring)
                .accessibilityIdentifier("restore-cancel-button")
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(LumaTheme.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
    }
}
