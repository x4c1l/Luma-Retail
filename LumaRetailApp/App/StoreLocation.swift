import Foundation

/// Resolves the database file inside Application Support.
enum StoreLocation {
    static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("LumaRetail", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        applyFileProtection(to: directory, fileManager: fileManager)
        return directory.appendingPathComponent("luma.sqlite")
    }

    /// Technical Requirements §4: protect the database and its journal with
    /// iOS data protection. Access is needed while the app runs and after a
    /// device restart, so the file is locked until the first unlock after boot.
    /// Compiled on iOS only; Linux has no data protection classes.
    private static func applyFileProtection(to directory: URL, fileManager: FileManager) {
        #if os(iOS)
        try? fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        #endif
    }
}
