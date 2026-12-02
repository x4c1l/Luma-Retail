import SwiftUI
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// D01 · Welcome: Luma wordmark, short purpose, offline V1 capability pills,
/// primary Mulai action, and Pulihkan cadangan connected to D25 (ONB-01, DAT-01).
/// Preserves Luma visual identity without copying the reference storefront artwork.
struct WelcomeView: View {
    let onStart: () -> Void
    @ObservedObject var backupRestore: BackupRestoreModel

    private let highlights: [(icon: String, label: String)] = [
        ("cart", "Kasir offline"),
        ("shippingbox", "Stok & satuan"),
        ("externaldrive", "Cadangan lokal")
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 28)

                ZStack {
                    Circle()
                        .fill(LumaTheme.sage)
                        .frame(width: 76, height: 76)
                        .overlay(
                            Circle()
                                .stroke(LumaTheme.forest.opacity(0.22), lineWidth: 1)
                        )
                    Image(systemName: "storefront.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(LumaTheme.forest)
                }
                .accessibilityHidden(true)

                VStack(spacing: 10) {
                    Text("Luma")
                        .font(.system(size: 44, weight: .bold, design: .serif))
                        .foregroundStyle(LumaTheme.ink)
                        .accessibilityAddTraits(.isHeader)

                    Text("Catat penjualan dan stok toko dalam satu aplikasi.")
                        .font(LumaTheme.body)
                        .foregroundStyle(LumaTheme.ink.opacity(0.78))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        ForEach(highlights, id: \.label) { item in
                            highlightPill(icon: item.icon, label: item.label)
                        }
                    }

                    VStack(spacing: 8) {
                        ForEach(highlights, id: \.label) { item in
                            highlightPill(icon: item.icon, label: item.label)
                        }
                    }
                }
                .padding(.top, 4)

                Spacer(minLength: 20)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                if let errorMessage = backupRestore.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("welcome-restore-error")
                }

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
                        Label("Pulihkan cadangan", systemImage: "arrow.down.doc")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .disabled(backupRestore.isInspecting || backupRestore.isRestoring)
                .accessibilityIdentifier("welcome-restore")
            }
            .padding(24)
            .background(LumaTheme.paper)
        }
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

    private func highlightPill(icon: String, label: String) -> some View {
        Label(label, systemImage: icon)
            .font(LumaTheme.helper.weight(.medium))
            .foregroundStyle(LumaTheme.forest)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(LumaTheme.sage, in: Capsule())
    }
}
