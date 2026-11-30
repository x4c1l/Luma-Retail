import CSQLite
import Foundation

/// Passing this destructor to `sqlite3_bind_text` tells SQLite to copy the
/// bound bytes, so the Swift string can be released after the call.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A prepared statement. Finalized on deinit so an error path cannot leak it.
final class SQLiteStatement {
    private let database: OpaquePointer
    private let statement: OpaquePointer

    init(database: OpaquePointer, statement: OpaquePointer) {
        self.database = database
        self.statement = statement
    }

    deinit {
        sqlite3_finalize(statement)
    }

    func bindText(_ value: String, at index: Int32) throws {
        let result = sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
        try check(result)
    }

    func bindOptionalText(_ value: String?, at index: Int32) throws {
        if let value {
            try bindText(value, at: index)
        } else {
            let result = sqlite3_bind_null(statement, index)
            try check(result)
        }
    }

    func bindInt64(_ value: Int64, at index: Int32) throws {
        let result = sqlite3_bind_int64(statement, index, value)
        try check(result)
    }

    func bindOptionalInt64(_ value: Int64?, at index: Int32) throws {
        if let value {
            try bindInt64(value, at: index)
        } else {
            let result = sqlite3_bind_null(statement, index)
            try check(result)
        }
    }

    /// Advances one row. Returns `false` when the statement is done.
    func step() throws -> Bool {
        let result = sqlite3_step(statement)
        switch result {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw StoreError.sqlite(code: result, message: messageText())
        }
    }

    /// Runs a statement that returns no rows.
    func run() throws {
        _ = try step()
    }

    func reset() throws {
        let resetResult = sqlite3_reset(statement)
        let clearResult = sqlite3_clear_bindings(statement)
        if resetResult != SQLITE_OK {
            throw StoreError.sqlite(code: resetResult, message: messageText())
        }
        if clearResult != SQLITE_OK {
            throw StoreError.sqlite(code: clearResult, message: messageText())
        }
    }

    func columnText(_ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, index) else {
            return nil
        }
        return String(cString: pointer)
    }

    func columnInt64(_ index: Int32) -> Int64 {
        sqlite3_column_int64(statement, index)
    }

    /// True when the column holds SQL NULL, as opposed to an empty string.
    func isNull(_ index: Int32) -> Bool {
        sqlite3_column_type(statement, index) == SQLITE_NULL
    }

    var changes: Int32 {
        sqlite3_changes(database)
    }

    private func check(_ result: Int32) throws {
        guard result == SQLITE_OK else {
            throw StoreError.sqlite(code: result, message: messageText())
        }
    }

    private func messageText() -> String {
        String(cString: sqlite3_errmsg(database))
    }
}
