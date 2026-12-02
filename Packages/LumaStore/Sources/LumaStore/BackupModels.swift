import Foundation

/// Versioned `.lumabackup` envelope written by D24 export and validated before
/// D25 restore preview (Technical Requirements §6).
public struct BackupEnvelope: Codable, Equatable, Sendable {
    public static let expectedMagic = "com.lumaretail.backup"
    public static let currentFormatVersion = 2
    public static let supportedFormatVersions = 1...2

    public let magic: String
    public let formatVersion: Int
    public let minimumReaderVersion: Int?
    public let schemaVersion: Int32
    public let exportedAtMs: Int64
    public let appVersion: String?
    public let metadata: BackupMetadata?
    public let payloadEncoding: String?
    public let payloadSHA256: String
    public let payload: String

    public init(
        magic: String = BackupEnvelope.expectedMagic,
        formatVersion: Int = BackupEnvelope.currentFormatVersion,
        minimumReaderVersion: Int? = 1,
        schemaVersion: Int32,
        exportedAtMs: Int64,
        appVersion: String? = nil,
        metadata: BackupMetadata?,
        payloadEncoding: String? = "sqlite-base64",
        payloadSHA256: String,
        payload: String
    ) {
        self.magic = magic
        self.formatVersion = formatVersion
        self.minimumReaderVersion = minimumReaderVersion
        self.schemaVersion = schemaVersion
        self.exportedAtMs = exportedAtMs
        self.appVersion = appVersion
        self.metadata = metadata
        self.payloadEncoding = payloadEncoding
        self.payloadSHA256 = payloadSHA256
        self.payload = payload
    }
}

/// Summary displayed on D25 before the owner confirms replacing live data.
public struct BackupMetadata: Codable, Equatable, Sendable {
    public let shopName: String
    public let exportedAtMs: Int64
    public let productCount: Int
    public let saleCount: Int
    public let stockMovementCount: Int?

    public init(
        shopName: String,
        exportedAtMs: Int64,
        productCount: Int,
        saleCount: Int,
        stockMovementCount: Int? = nil
    ) {
        self.shopName = shopName
        self.exportedAtMs = exportedAtMs
        self.productCount = productCount
        self.saleCount = saleCount
        self.stockMovementCount = stockMovementCount
    }

    public var exportedAt: Date {
        Date(epochMilliseconds: exportedAtMs)
    }
}

/// Protected temporary `.lumabackup` artifact produced before passing to Files.
/// Call `cleanup()` on completion, cancellation, or failure.
public struct ExportedBackupArtifact: Sendable {
    public let fileURL: URL
    public let stagingDirectoryURL: URL
    public let metadata: BackupMetadata

    public init(fileURL: URL, stagingDirectoryURL: URL, metadata: BackupMetadata) {
        self.fileURL = fileURL
        self.stagingDirectoryURL = stagingDirectoryURL
        self.metadata = metadata
    }

    public func cleanup(fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: stagingDirectoryURL)
    }
}

/// Validated, migrated, and staged backup database ready for D25 confirmation.
/// Call `cleanup()` if the owner cancels restore.
public struct StagedBackupPreview: Equatable, Sendable {
    public let shopName: String
    public let exportedAt: Date
    public let formatVersion: Int
    public let schemaVersion: Int32
    public let productCount: Int
    public let saleCount: Int
    public let stockMovementCount: Int
    public let stagedDatabaseURL: URL
    public let stagingDirectoryURL: URL

    public init(
        shopName: String,
        exportedAt: Date,
        formatVersion: Int,
        schemaVersion: Int32,
        productCount: Int,
        saleCount: Int,
        stockMovementCount: Int,
        stagedDatabaseURL: URL,
        stagingDirectoryURL: URL
    ) {
        self.shopName = shopName
        self.exportedAt = exportedAt
        self.formatVersion = formatVersion
        self.schemaVersion = schemaVersion
        self.productCount = productCount
        self.saleCount = saleCount
        self.stockMovementCount = stockMovementCount
        self.stagedDatabaseURL = stagedDatabaseURL
        self.stagingDirectoryURL = stagingDirectoryURL
    }

    public func cleanup(fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: stagingDirectoryURL)
    }
}

/// Fault injection points for deterministic interruption, commit-marker,
/// and cleanup-failure testing.
public enum RestoreFaultPoint: Sendable {
    case duringFileCopy
    case duringVerificationAfterSwap
    case duringFinalCommitMarker
    case duringRollbackCleanup
}

/// Errors surfaced during `.lumabackup` export, validation, and restore.
public enum BackupError: Error, Equatable, Sendable {
    case shopNotConfigured
    case fileTooLarge
    case invalidFileFormat
    case unsupportedNewerVersion(Int)
    case checksumMismatch
    case corruptedData(String)
    case integrityCheckFailed(String)
    case restoreFailed(String)

    public var userMessage: String {
        switch self {
        case .shopNotConfigured:
            return "Profil toko belum ada, sehingga cadangan belum bisa dibuat."
        case .fileTooLarge:
            return "Ukuran file cadangan melebihi batas yang didukung."
        case .invalidFileFormat:
            return "File bukan cadangan Luma Retail (.lumabackup) yang valid."
        case .unsupportedNewerVersion:
            return "Versi file cadangan lebih baru dari aplikasi ini. Perbarui aplikasi terlebih dahulu."
        case .checksumMismatch:
            return "File cadangan rusak atau terpotong (checksum tidak cocok)."
        case .corruptedData(let reason), .integrityCheckFailed(let reason):
            return reason
        case .restoreFailed(let reason):
            return reason
        }
    }
}

/// Persistence contract for D24/D25 manual backup and restore.
public protocol BackupStore: Sendable {
    func exportBackupToStaging(appVersion: String?) async throws -> ExportedBackupArtifact
    func exportBackup(to destinationURL: URL, appVersion: String?) async throws -> BackupMetadata
    func inspectBackup(at fileURL: URL) async throws -> StagedBackupPreview
    func replaceStore(using staged: StagedBackupPreview, fault: RestoreFaultPoint?) async throws -> Shop
}

public extension BackupStore {
    func exportBackupToStaging(appVersion: String? = nil) async throws -> ExportedBackupArtifact {
        try await exportBackupToStaging(appVersion: appVersion)
    }

    func exportBackup(to destinationURL: URL, appVersion: String? = nil) async throws -> BackupMetadata {
        try await exportBackup(to: destinationURL, appVersion: appVersion)
    }

    func replaceStore(using staged: StagedBackupPreview) async throws -> Shop {
        try await replaceStore(using: staged, fault: nil)
    }
}
