import CSQLite
import Foundation

/// One SQLite connection.
///
/// Not thread safe on its own: callers serialize access. `LumaStore` is an
/// actor and owns a single connection, so every read and write for one database
/// file runs one at a time.
final class SQLiteConnection {
    private var handle: OpaquePointer?

    init(path: String) throws {
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let result = sqlite3_open_v2(path, &database, flags, nil)
        guard result == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) }
                ?? "unable to open the database"
            if let database {
                sqlite3_close_v2(database)
            }
            throw StoreError.sqlite(code: result, message: message)
        }
        handle = database
        sqlite3_extended_result_codes(database, 1)
        sqlite3_busy_timeout(database, 5_000)
    }

    deinit {
        close()
    }

    func close() {
        if let handle {
            sqlite3_close_v2(handle)
        }
        handle = nil
    }

    /// Runs one or more statements without parameters.
    func execute(_ sql: String) throws {
        guard let handle else {
            throw StoreError.sqlite(code: SQLITE_MISUSE, message: "database is closed")
        }
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        guard result == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) } ?? errorMessageText()
            if let errorMessage {
                sqlite3_free(errorMessage)
            }
            throw StoreError.sqlite(code: result, message: message)
        }
        if let errorMessage {
            sqlite3_free(errorMessage)
        }
    }

    func prepare(_ sql: String) throws -> SQLiteStatement {
        guard let handle else {
            throw StoreError.sqlite(code: SQLITE_MISUSE, message: "database is closed")
        }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw StoreError.sqlite(code: result, message: errorMessageText())
        }
        return SQLiteStatement(database: handle, statement: statement)
    }

    /// Executes a scalar integer query, for example `PRAGMA user_version`.
    func scalarInt(_ sql: String) throws -> Int64 {
        let statement = try prepare(sql)
        guard try statement.step() else {
            return 0
        }
        return statement.columnInt64(0)
    }

    /// Executes a scalar text query, for example `PRAGMA journal_mode`.
    func scalarText(_ sql: String) throws -> String? {
        let statement = try prepare(sql)
        guard try statement.step() else {
            return nil
        }
        return statement.columnText(0)
    }

    /// Runs `body` inside `BEGIN IMMEDIATE` and commits, or rolls back on any
    /// thrown error. Nested transactions are not supported.
    func withWriteTransaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func errorMessageText() -> String {
        guard let handle else { return "database is closed" }
        return String(cString: sqlite3_errmsg(handle))
    }

    var isOpen: Bool { handle != nil }
    var rawHandle: OpaquePointer? { handle }
}
