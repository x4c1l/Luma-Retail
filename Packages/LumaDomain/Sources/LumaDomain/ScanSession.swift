import Foundation

/// Identifies one camera capture or one screen session.
///
/// Every camera callback, presence probe, and async lookup carries the token it
/// was created under. Once the session that issued the token is invalidated, any
/// event still in flight is dropped instead of landing on the next session's
/// clean state.
public struct ScanSessionToken: Hashable, Sendable, Comparable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static func < (lhs: ScanSessionToken, rhs: ScanSessionToken) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Issues session tokens and answers whether a token is still the current one.
///
/// `open()` invalidates every token issued before it and returns the new one;
/// `close()` invalidates the current token and leaves the registry empty. One
/// comparison therefore covers three separate races: a camera callback that was
/// queued before `stop()`, a `start()` that finishes after the screen closed, and
/// a catalog lookup that finishes after the scan session ended.
public struct ScanSessionRegistry: Equatable, Sendable {
    private var lastIssued: UInt64 = 0
    public private(set) var current: ScanSessionToken?

    public init() {}

    /// Invalidates the previous token and issues the next one.
    @discardableResult
    public mutating func open() -> ScanSessionToken {
        lastIssued &+= 1
        let token = ScanSessionToken(rawValue: lastIssued)
        current = token
        return token
    }

    /// Invalidates the current token. Later calls to `isCurrent` fail for it.
    public mutating func close() {
        guard current != nil else { return }
        current = nil
        lastIssued &+= 1
    }

    public func isCurrent(_ token: ScanSessionToken) -> Bool {
        current == token
    }
}
