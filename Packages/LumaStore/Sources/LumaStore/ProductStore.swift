import Foundation

/// The catalog surface the product screens depend on.
///
/// `LumaStore` is the production conformance and owns the only writer, so the
/// UI never opens a second connection.
public protocol ProductStore: Sendable {
    /// Products matching a text search and an activity filter, sorted by name.
    func listProducts(_ query: ProductQuery) async throws -> [ProductSummary]
    /// One product with its balance and barcode, or `nil` when it is unknown.
    func product(id: UUID) async throws -> Product?
    /// Creates a product plus its base unit, barcode and opening balance.
    func createProduct(_ draft: ProductDraft) async throws -> Product
    /// Updates name, category, price, cost and barcode of an existing product.
    func updateProduct(_ draft: ProductDraft) async throws -> Product
    /// Hides the product and frees its barcodes for another active product.
    func archiveProduct(id: UUID) async throws
    /// Makes an archived product active again when no active product holds its
    /// barcodes. Throws `StoreError.duplicateBarcode` otherwise.
    func restoreProduct(id: UUID) async throws
    /// Stock history of one product, oldest first.
    func stockMovements(productID: UUID) async throws -> [StockMovement]
    /// Every unit of a product, base unit first, then by label.
    func units(productID: UUID) async throws -> [ProductUnit]
    /// One unit, or `nil` when it is unknown.
    func unit(id: UUID) async throws -> ProductUnit?
    /// Adds an alternative unit with its factor, optional price and barcode.
    func createUnit(_ draft: UnitDraft) async throws -> ProductUnit
    /// Edits label, factor, price and barcode of an alternative unit. The base
    /// unit is edited through the product form instead.
    func updateUnit(_ draft: UnitDraft) async throws -> ProductUnit
    /// Hides an alternative unit from new sales. Refused while a cart line uses
    /// it, so no open cart holds a unit it can no longer pay for.
    func archiveUnit(id: UUID) async throws
}
