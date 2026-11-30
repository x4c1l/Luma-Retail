import Foundation

/// Errors raised by the local store.
public enum StoreError: Error, Equatable, Sendable {
    /// SQLite returned a failure code.
    case sqlite(code: Int32, message: String)
    /// The database already holds a different shop. Luma Retail keeps exactly
    /// one shop per installation.
    case shopAlreadyExists
    /// A value does not satisfy a stored constraint.
    case invalidValue(String)
}
