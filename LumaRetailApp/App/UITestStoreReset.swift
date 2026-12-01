#if DEBUG
import Foundation

/// UI test harness route (`ci/e2e`).
///
/// `xcodebuild test` reinstalls the app but keeps its container, so a second
/// end-to-end run would start on Beranda instead of the welcome screen. With
/// `-lumaResetStore` the owner database is removed before the store opens, so
/// every run begins from D01 on a clean install.
///
/// The whole file sits inside `#if DEBUG`: a release build has no parser, no
/// branch and no way to delete a file.
enum UITestStoreReset {
    static let argument = "-lumaResetStore"

    /// Deletes `luma.sqlite` and its journal when the launch argument is set.
    ///
    /// Called before `AppSession.makeDefault()`. A missing file is not an
    /// error: the first launch of a fresh container has nothing to remove.
    static func applyIfRequested(
        _ arguments: [String] = ProcessInfo.processInfo.arguments,
        fileManager: FileManager = .default
    ) {
        guard arguments.contains(argument) else { return }
        guard let url = try? StoreLocation.defaultDatabaseURL(fileManager: fileManager) else {
            return
        }
        for suffix in ["", "-wal", "-shm"] {
            let path = url.path + suffix
            guard fileManager.fileExists(atPath: path) else { continue }
            try? fileManager.removeItem(atPath: path)
        }
    }
}
#endif
