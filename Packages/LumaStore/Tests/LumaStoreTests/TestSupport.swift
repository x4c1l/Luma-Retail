import XCTest
@testable import LumaStore

struct TestDatabase {
    let directory: URL
    let url: URL

    func open() throws -> LumaStore {
        try LumaStore(databaseURL: url)
    }

    func rawConnection() throws -> SQLiteConnection {
        try SQLiteConnection(path: url.path)
    }
}

extension XCTestCase {
    /// Creates a unique file-based database under the system temporary
    /// directory and removes it when the test finishes.
    func makeTestDatabase(function: StaticString = #function) throws -> TestDatabase {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-store-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return TestDatabase(
            directory: directory,
            url: directory.appendingPathComponent("luma.sqlite")
        )
    }
}

func makeShop(name: String = "Warung Bu Sari", id: UUID = UUID()) throws -> Shop {
    try Shop(
        id: id,
        name: name,
        phone: "0812-3456-7890",
        timeZoneIdentifier: "Asia/Jakarta",
        ppnEnabled: false,
        ppnRateBasisPoints: 0
    )
}

/// A fixed timestamp so persisted dates compare exactly.
let fixtureDate = Date(timeIntervalSince1970: 1_733_000_000)
