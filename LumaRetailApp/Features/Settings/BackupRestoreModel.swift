import Combine
import Foundation
import LumaStore
import SwiftUI
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

#if canImport(UniformTypeIdentifiers)
extension UTType {
    static let lumaBackup = UTType(exportedAs: "com.lumaretail.backup", conformingTo: .json)
}
#endif

/// FileDocument wrapper used by SwiftUI `.fileExporter` for `.lumabackup`.
struct LumaBackupDocument: FileDocument {
    #if canImport(UniformTypeIdentifiers)
    static var readableContentTypes: [UTType] { [.lumaBackup, .json, .data] }
    #endif

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw BackupError.invalidFileFormat
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Shared coordinator for D24 manual Files export, D01/D24 file import,
/// and D25 restore preview & replacement.
@MainActor
final class BackupRestoreModel: ObservableObject {
    @Published private(set) var lastExportedAt: Date?
    @Published private(set) var isExporting = false
    @Published private(set) var isInspecting = false
    @Published private(set) var isRestoring = false
    @Published var isExporterPresented = false
    @Published var isImporterPresented = false
    @Published var exportedDocument: LumaBackupDocument?
    @Published var exportedFilename = "luma-retail.lumabackup"
    @Published var stagedPreview: StagedBackupPreview?
    /// File name the owner picked in Files, shown in the D25 summary card.
    @Published private(set) var stagedBackupFilename: String?
    /// Real shop name for the D24 local-data summary; `nil` before setup.
    @Published private(set) var localShopName: String?
    @Published var errorMessage: String?
    @Published var confirmationMessage: String?

    private let store: any BackupStore & OnboardingStore
    private let defaults: UserDefaults
    private var activeExportArtifact: ExportedBackupArtifact?

    private let lastExportedKey = "luma.retail.backup.last_exported_at_ms"
    static let phoneConsentDefaultsKey = "luma.retail.phone.transmission_consent"

    /// Called after a verified restore completes so `AppSession` refreshes
    /// `shop`, clears printer pairing, and reloads all tab models.
    var onRestored: ((Shop) async -> Void)?

    init(store: any BackupStore & OnboardingStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        let recordedMs = defaults.double(forKey: lastExportedKey)
        if recordedMs > 0 {
            self.lastExportedAt = Date(timeIntervalSince1970: Double(Int64(recordedMs)) / 1000)
        }
    }

    var rowDetail: String {
        if let lastExportedAt {
            return "Terakhir \(ProductFormat.date(lastExportedAt))"
        }
        return "Ekspor dan pulihkan"
    }

    func clearMessages() {
        errorMessage = nil
        confirmationMessage = nil
    }

    // MARK: - D24 Local summary

    /// Reads the single shop row so the hero line can name the shop honestly
    /// instead of showing a placeholder. A missing shop keeps the generic copy.
    func refreshLocalDataSummary() async {
        localShopName = try? await store.loadShop()?.name
    }

    // MARK: - D24 Export

    func prepareExport(appVersion: String?) async {
        guard !isExporting && !isInspecting && !isRestoring else { return }
        isExporting = true
        errorMessage = nil
        confirmationMessage = nil
        defer { isExporting = false }

        cleanupExportArtifact()
        do {
            let artifact = try await store.exportBackupToStaging(appVersion: appVersion)
            let data = try Data(contentsOf: artifact.fileURL)
            activeExportArtifact = artifact
            exportedDocument = LumaBackupDocument(data: data)
            exportedFilename = artifact.fileURL.lastPathComponent
            isExporterPresented = true
        } catch {
            cleanupExportArtifact()
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Gagal menyiapkan file cadangan. Periksa ruang penyimpanan lalu coba lagi."
            )
        }
    }

    func handleExportResult(_ result: Result<URL, Error>) {
        defer {
            cleanupExportArtifact()
            exportedDocument = nil
        }
        switch result {
        case .success:
            let now = Date()
            lastExportedAt = now
            defaults.set(Double(Int64((now.timeIntervalSince1970 * 1000).rounded())), forKey: lastExportedKey)
            confirmationMessage = "File cadangan berhasil disimpan."
            errorMessage = nil
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                return
            }
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Ekspor file cadangan gagal. Periksa lokasi tujuan dan ruang penyimpanan."
            )
        }
    }

    func handleExporterDismissedWithoutCompletion() {
        guard !isExporterPresented else { return }
        cleanupExportArtifact()
        exportedDocument = nil
    }

    private func cleanupExportArtifact() {
        activeExportArtifact?.cleanup()
        activeExportArtifact = nil
    }

    // MARK: - D01 / D24 Import -> D25 Preview

    func handleImportResult(_ result: Result<[URL], Error>) async {
        switch result {
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                return
            }
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "File cadangan tidak dapat dibuka dari Files."
            )
        case .success(let urls):
            guard let url = urls.first else { return }
            await inspectSelectedFile(at: url)
        }
    }

    func inspectSelectedFile(at sourceURL: URL) async {
        guard !isInspecting && !isRestoring else { return }
        isInspecting = true
        errorMessage = nil
        confirmationMessage = nil
        defer { isInspecting = false }

        stagedPreview?.cleanup()
        stagedPreview = nil
        stagedBackupFilename = nil

        let localCopyDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-import-scope-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: localCopyDir) }

        do {
            try FileManager.default.createDirectory(at: localCopyDir, withIntermediateDirectories: true)
            #if os(iOS)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: localCopyDir.path
            )
            #endif
            let localCopyURL = localCopyDir.appendingPathComponent("selected.lumabackup")

            // Security-scoped access exists only on Darwin; the Linux harness
            // compiles this same file to exercise the restore model.
            #if canImport(Darwin)
            let didAccess = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }
            #endif
            try FileManager.default.copyItem(at: sourceURL, to: localCopyURL)

            let preview = try await store.inspectBackup(at: localCopyURL)
            stagedBackupFilename = sourceURL.lastPathComponent
            stagedPreview = preview
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "File cadangan tidak valid atau rusak."
            )
        }
    }

    // MARK: - D25 Confirm / Cancel

    func cancelRestore() {
        stagedPreview?.cleanup()
        stagedPreview = nil
        stagedBackupFilename = nil
    }

    func confirmRestore() async {
        guard !isRestoring, let preview = stagedPreview else { return }
        isRestoring = true
        errorMessage = nil
        defer { isRestoring = false }

        do {
            let restoredShop = try await store.replaceStore(using: preview)
            // Technical Requirements §6: keep consent to retransmit a phone off
            // on a restored/new installation until explicitly granted.
            defaults.set(false, forKey: Self.phoneConsentDefaultsKey)
            stagedPreview = nil
            stagedBackupFilename = nil
            await onRestored?(restoredShop)
            confirmationMessage = "Data toko \(restoredShop.name) berhasil dipulihkan."
        } catch {
            stagedPreview?.cleanup()
            stagedPreview = nil
            stagedBackupFilename = nil
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Pemulihan gagal. Data toko sebelumnya tetap dipertahankan."
            )
        }
    }

    /// Used by the DEBUG screenshot harness to display D25 deterministically.
    func setPreviewForScreenshot(_ preview: StagedBackupPreview) {
        stagedPreview = preview
    }
}
