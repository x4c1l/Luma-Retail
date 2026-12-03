import Foundation

/// What Beranda's alert area (D04) and the alert screen (D05) are showing.
///
/// The screen has one intent: the active products whose recorded balance is
/// below zero. A read is started with a ticket, and its result is published only
/// while that ticket is still the newest one, so a slow or abandoned refresh can
/// never overwrite a newer answer.
///
/// The states stay apart on purpose:
/// - `.loading` is "still checking", never "Stok terkendali".
/// - `.failed` carries the retry message and holds no rows, so a broken read
///   cannot look like a healthy stock.
/// - `.loaded` with no rows is the only state that means "Stok terkendali".
///
/// This is a plain value type with no I/O, so those cases are covered by Linux
/// tests instead of only by reading the view.
public struct StockAlertBoard: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Nothing has been read yet. D04 shows the same checking state as
        /// `.loading`, so a first appearance never flickers through "healthy".
        case idle
        case loading
        case loaded
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    /// Active products below zero, ordered by name by the store.
    public private(set) var products: [ProductSummary] = []

    private var generation = 0

    public init() {}

    /// Proof that a result answers the read the board asked for. Only the board
    /// hands these out, so a caller cannot fabricate a current one.
    public struct ReadTicket: Equatable, Sendable {
        fileprivate let generation: Int
    }

    public var alertCount: Int { products.count }

    /// Only a successful read with no rows may claim the stock is controlled.
    public var isHealthy: Bool {
        phase == .loaded && products.isEmpty
    }

    /// Whether Beranda D04 should show the alert card: only when negative balances exist
    /// or the alert read failed. Healthy stock (`.loaded` with no rows) and `.idle`/`.loading`
    /// stay absent on D04 while D05 continues to show `"Stok terkendali"` when opened directly.
    public var showsHomeAlertBanner: Bool {
        !products.isEmpty || errorMessage != nil
    }

    public var errorMessage: String? {
        guard case .failed(let message) = phase else { return nil }
        return message
    }

    // MARK: - Reads

    /// Starts a read. The rows shown before are dropped at once, so a failed
    /// refresh shows its error instead of yesterday's alert list.
    public mutating func beginRead() -> ReadTicket {
        generation += 1
        phase = .loading
        products = []
        return ReadTicket(generation: generation)
    }

    /// Publishes the rows when the ticket is still the current one.
    @discardableResult
    public mutating func finishRead(
        _ ticket: ReadTicket,
        with newProducts: [ProductSummary]
    ) -> Bool {
        guard ticket.generation == generation else { return false }
        products = newProducts
        phase = .loaded
        return true
    }

    /// A failed read clears the rows and names the error, so the screen can tell
    /// "could not check" from "everything is fine".
    @discardableResult
    public mutating func failRead(
        _ ticket: ReadTicket,
        message: String
    ) -> Bool {
        guard ticket.generation == generation else { return false }
        products = []
        phase = .failed(message)
        return true
    }
}
