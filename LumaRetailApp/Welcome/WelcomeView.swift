import SwiftUI
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// D01 Welcome: Luma wordmark, purpose line, primary Mulai action, and
/// Pulihkan cadangan entry via Files (DAT-01, ONB-01).
struct WelcomeView: View {
    let onStart: () -> Void
    @ObservedObject var backupRestore: BackupRestoreModel

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer(minLength: 0)

            Text("Luma")
                .font(.system(size: 44, weight: .bold, design: .serif))
                .foregroundStyle(LumaTheme.ink)

            Text("Catat penjualan dan stok toko dalam satu aplikasi.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))

            Spacer(minLength: 0)

            if let errorMessage = backupRestore.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .accessibilityIdentifier("welcome-restore-error")
            }

            VStack(spacing: 12) {
                Button(action: onStart) {
                    Text("Mulai")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .disabled(backupRestore.isInspecting || backupRestore.isRestoring)
                .accessibilityIdentifier("welcome-start")

                Button {
                    backupRestore.clearMessages()
                    backupRestore.isImporterPresented = true
                } label: {
                    if backupRestore.isInspecting {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    } else {
                        Text("Pulihkan cadangan")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .disabled(backupRestore.isInspecting || backupRestore.isRestoring)
                .accessibilityIdentifier("welcome-restore")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(LumaTheme.paper.ignoresSafeArea())
        #if canImport(UniformTypeIdentifiers)
        .fileImporter(
            isPresented: $backupRestore.isImporterPresented,
            allowedContentTypes: [.lumaBackup, .json, .data],
            allowsMultipleSelection: false
        ) { result in
            Task { await backupRestore.handleImportResult(result) }
        }
        #endif
        .sheet(isPresented: Binding(
            get: { backupRestore.stagedPreview != nil },
            set: { if !$0 { backupRestore.cancelRestore() } }
        )) {
            if let preview = backupRestore.stagedPreview {
                RestoreReviewSheet(
                    preview: preview,
                    hasExistingShop: false,
                    isRestoring: backupRestore.isRestoring,
                    onConfirm: { Task { await backupRestore.confirmRestore() } },
                    onCancel: { backupRestore.cancelRestore() }
                )
            }
        }
    }
}
