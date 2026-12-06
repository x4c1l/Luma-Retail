import Combine
import Foundation
import LumaDomain
import LumaStore

/// Catalog state for the product screens (D06–D08).
///
/// Views never touch the store directly: this model owns the search text, the
/// activity filter, the list, and every write. `LumaStore` remains the single
/// database writer, so the screens only call through here.
@MainActor
final class ProductCatalogModel: ObservableObject {
    /// What the D06 filter chip shows.
    enum Filter: String, CaseIterable, Identifiable {
        case active
        case negativeStock
        case archived

        var id: String { rawValue }

        var label: String {
            switch self {
            case .active: return "Aktif"
            case .negativeStock: return "Stok minus"
            case .archived: return "Arsip"
            }
        }

        var storeFilter: ProductActivityFilter {
            switch self {
            case .active, .negativeStock: return .active
            case .archived: return .archived
            }
        }
    }

    @Published var searchText = ""
    @Published var filter: Filter = .active
    @Published private(set) var products: [ProductSummary] = []
    @Published private(set) var activeCount = 0
    @Published private(set) var negativeStockCount = 0
    @Published private(set) var archivedCount = 0
    @Published private(set) var alternativeUnitSummaries: [UUID: String] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    var totalProductCount: Int {
        activeCount + archivedCount
    }

    func count(for filter: Filter) -> Int {
        switch filter {
        case .active: return activeCount
        case .negativeStock: return negativeStockCount
        case .archived: return archivedCount
        }
    }
    /// Active vs archived product readiness for Beranda D04, independent of
    /// D06's active search text and activity filter.
    @Published private(set) var homeCatalogStatus: HomeJourneyBoard.CatalogStatus = .idle
    /// Active products previewed on D04 Jual Cepat tiles without mutating D06 state.
    @Published private(set) var homeQuickProducts: [ProductSummary] = []

    private let store: any ProductStore & StockStore
    private var generation = 0
    private var homeCatalogGeneration = 0

    init(store: any ProductStore & StockStore) {
        self.store = store
    }

    /// Identity of the current query. The list refreshes when it changes.
    var queryKey: String {
        "\(filter.rawValue)|\(searchText)"
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Reloads the list for the current search and filter.
    ///
    /// A slower refresh must not overwrite the result of a newer one, so each
    /// call takes a token and only the newest token may publish.
    func refresh() async {
        generation += 1
        let token = generation
        let query = queryKey
        isLoading = true
        defer {
            if token == generation {
                isLoading = false
            }
        }
        do {
            let all = try await store.listProducts(ProductQuery(search: "", filter: .all))
            let found = try await store.listProducts(
                ProductQuery(search: searchText, filter: filter.storeFilter)
            )
            let filtered = filter == .negativeStock
                ? found.filter(\.balance.isNegative)
                : found
            var unitSummaries: [UUID: String] = [:]
            for product in filtered {
                if let units = try? await store.units(productID: product.id) {
                    let alternatives = units.filter { !$0.isBase && $0.isActive }
                    if let first = alternatives.first,
                       let amount = UnitMath.equivalenceText(factorThousandths: first.factor.thousandths) {
                        if alternatives.count == 1 {
                            unitSummaries[product.id] = "1 \(first.label) = \(amount)"
                        } else {
                            unitSummaries[product.id] = "1 \(first.label) = \(amount) · +\(alternatives.count - 1) satuan"
                        }
                    }
                }
            }
            guard token == generation, query == queryKey else { return }
            let active = all.filter(\.isActive)
            activeCount = active.count
            negativeStockCount = active.filter(\.balance.isNegative).count
            archivedCount = all.count - active.count
            alternativeUnitSummaries = unitSummaries
            products = filtered
            errorMessage = nil
        } catch {
            guard token == generation else { return }
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Daftar produk gagal dimuat. Coba lagi."
            )
        }
    }

    /// Reads active vs archived catalog counts for D04 without touching D06's
    /// search query or filter chips. Keeps the last known state across background
    /// refreshes unless a read fails, and drops stale out-of-order responses.
    func loadHomeCatalogStatus() async {
        homeCatalogGeneration += 1
        let token = homeCatalogGeneration
        switch homeCatalogStatus {
        case .idle, .failed:
            homeCatalogStatus = .loading
        case .loading, .loaded:
            break
        }
        do {
            let all = try await store.listProducts(ProductQuery(search: "", filter: .all))
            guard token == homeCatalogGeneration else { return }
            let activeProducts = all.filter(\.isActive)
            let activeCount = activeProducts.count
            let archivedCount = all.count - activeCount
            homeQuickProducts = Array(activeProducts.prefix(2))
            homeCatalogStatus = .loaded(
                activeProductCount: activeCount,
                archivedProductCount: archivedCount
            )
        } catch {
            guard token == homeCatalogGeneration else { return }
            homeCatalogStatus = .failed(
                StoreErrorMessage.text(
                    for: error,
                    fallback: "Daftar produk gagal dimuat. Coba lagi."
                )
            )
        }
    }

    func product(id: UUID) async throws -> Product? {
        try await store.product(id: id)
    }

    func stockMovements(productID: UUID) async throws -> [StockMovement] {
        try await store.stockMovements(productID: productID)
    }

    func units(productID: UUID) async throws -> [ProductUnit] {
        try await store.units(productID: productID)
    }

    func createUnit(_ draft: UnitDraft) async throws -> ProductUnit {
        try await store.createUnit(draft)
    }

    func updateUnit(_ draft: UnitDraft) async throws -> ProductUnit {
        try await store.updateUnit(draft)
    }

    func archiveUnit(id: UUID) async throws {
        try await store.archiveUnit(id: id)
    }

    func create(_ draft: ProductDraft) async throws -> Product {
        let created = try await store.createProduct(draft)
        await loadHomeCatalogStatus()
        return created
    }

    func update(_ draft: ProductDraft) async throws -> Product {
        let updated = try await store.updateProduct(draft)
        await loadHomeCatalogStatus()
        return updated
    }

    func archive(id: UUID) async throws {
        try await store.archiveProduct(id: id)
        await loadHomeCatalogStatus()
    }

    func restore(id: UUID) async throws {
        try await store.restoreProduct(id: id)
        await loadHomeCatalogStatus()
    }

    // MARK: - STK-01, STK-02, STK-03

    func receiveStock(_ request: StockReceiptRequest) async throws -> StockMovement {
        let movement = try await store.receiveStock(request)
        await loadHomeCatalogStatus()
        return movement
    }

    func correctStockCount(_ request: StockCountRequest) async throws -> StockMovement? {
        let movement = try await store.correctStockCount(request)
        await loadHomeCatalogStatus()
        return movement
    }

    func lastReceiptCost(productID: UUID) async throws -> Money? {
        try await store.lastReceiptCost(productID: productID)
    }
}
