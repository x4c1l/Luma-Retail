import Foundation

/// Readiness state machine for Beranda (D04, Design Brief §4, IMG_4088 / IMG_4103).
///
/// Beranda walks the owner cleanly from a brand-new shop through their first sale
/// without confusing today's Rp0 summary with a shop that has never sold:
/// - Empty active catalog (including archived-only catalogs) -> highlight **Tambah produk** (D07).
/// - Active catalog present with zero recorded sales (neither paid nor voided on
///   any day) -> highlight **Buat penjualan pertama** (opening the one active cart).
/// - Any recorded sale in store history (today or earlier, paid or voided) -> switch
///   to the active layout with **Jual Cepat** and compact quick actions.
/// - Loading or failed reads stay honest (`checking` / `failed`) instead of guessing.
public struct HomeJourneyBoard: Equatable, Sendable {
    public enum CatalogStatus: Equatable, Sendable {
        case idle
        case loading
        case loaded(activeProductCount: Int, archivedProductCount: Int)
        case failed(String)
    }

    public enum SalesStatus: Equatable, Sendable {
        case idle
        case loading
        case loaded(hasRecordedSales: Bool)
        case failed(String)
    }

    public enum Stage: Equatable, Sendable {
        /// Initial readiness check still in progress; never guesses an onboarding CTA.
        case checking
        /// Reading catalog or sales history failed; exposes retry instead of stale/empty copy.
        case failed(String)
        /// Active catalog has zero products (even if archived products exist).
        case needsFirstProduct(archivedProductCount: Int)
        /// Shop has active products and zero recorded sales across all history.
        case readyForFirstSale(activeProductCount: Int)
        /// Shop has recorded at least one sale in history (paid or voided, any business date).
        case activeShop
    }

    public struct CatalogTicket: Equatable, Sendable {
        fileprivate let generation: Int
    }

    public struct SalesTicket: Equatable, Sendable {
        fileprivate let generation: Int
    }

    private struct CatalogSummary: Equatable, Sendable {
        let active: Int
        let archived: Int
    }

    private var catalogGeneration = 0
    private var salesGeneration = 0

    private var catalogSummary: CatalogSummary?
    private var catalogError: String?

    private var hasRecordedSales: Bool?
    private var salesError: String?

    public init() {}

    /// Pure stage resolution used by both the stateful board and app models.
    public static func resolve(catalog: CatalogStatus, sales: SalesStatus) -> Stage {
        switch catalog {
        case .idle, .loading:
            return .checking
        case .failed(let message):
            return .failed(message)
        case .loaded(let activeCount, let archivedCount):
            guard activeCount > 0 else {
                return .needsFirstProduct(archivedProductCount: archivedCount)
            }
            switch sales {
            case .idle, .loading:
                return .checking
            case .failed(let message):
                return .failed(message)
            case .loaded(let recorded):
                return recorded ? .activeShop : .readyForFirstSale(activeProductCount: activeCount)
            }
        }
    }

    /// Combines the latest catalog and sales reads into the current stage,
    /// preserving last known values across background refreshes unless a read fails.
    public var stage: Stage {
        if let catalogError {
            return .failed(catalogError)
        }
        guard let catalogSummary else {
            return .checking
        }
        if catalogSummary.active == 0 {
            return .needsFirstProduct(archivedProductCount: catalogSummary.archived)
        }
        if let salesError {
            return .failed(salesError)
        }
        guard let hasRecordedSales else {
            return .checking
        }
        return hasRecordedSales ? .activeShop : .readyForFirstSale(activeProductCount: catalogSummary.active)
    }

    /// Helper copy for `.readyForFirstSale` so tests and Beranda share one source
    /// distinguishing an empty cart from a persisted multi-line draft.
    public static func firstSaleHelperText(activeProductCount: Int, cartLineCount: Int) -> String {
        if cartLineCount > 0 {
            return "Ada \(cartLineCount) baris di keranjang aktif. Lanjutkan untuk menyelesaikan penjualan pertama."
        }
        return "\(activeProductCount) produk aktif siap dijual. Masukkan barang ke keranjang untuk mencatat penjualan pertama."
    }

    public mutating func beginCatalogRead() -> CatalogTicket {
        catalogGeneration += 1
        if catalogSummary == nil {
            catalogError = nil
        }
        return CatalogTicket(generation: catalogGeneration)
    }

    @discardableResult
    public mutating func finishCatalogRead(
        _ ticket: CatalogTicket,
        products: [ProductSummary]
    ) -> Bool {
        guard ticket.generation == catalogGeneration else { return false }
        let activeCount = products.count(where: \.isActive)
        let archivedCount = products.count - activeCount
        catalogSummary = CatalogSummary(active: activeCount, archived: archivedCount)
        catalogError = nil
        return true
    }

    @discardableResult
    public mutating func failCatalogRead(_ ticket: CatalogTicket, message: String) -> Bool {
        guard ticket.generation == catalogGeneration else { return false }
        catalogSummary = nil
        catalogError = message
        return true
    }

    public mutating func beginSalesRead() -> SalesTicket {
        salesGeneration += 1
        if hasRecordedSales == nil {
            salesError = nil
        }
        return SalesTicket(generation: salesGeneration)
    }

    @discardableResult
    public mutating func finishSalesRead(
        _ ticket: SalesTicket,
        recentSales: [SaleSummary],
        today: SalesDay
    ) -> Bool {
        guard ticket.generation == salesGeneration else { return false }
        hasRecordedSales = !recentSales.isEmpty || today.saleCount > 0 || !today.voids.isEmpty
        salesError = nil
        return true
    }

    @discardableResult
    public mutating func failSalesRead(_ ticket: SalesTicket, message: String) -> Bool {
        guard ticket.generation == salesGeneration else { return false }
        hasRecordedSales = nil
        salesError = message
        return true
    }
}
