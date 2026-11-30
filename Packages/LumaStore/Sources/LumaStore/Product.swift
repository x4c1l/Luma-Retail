import Foundation
import LumaDomain

/// Where the recorded last cost came from.
public enum CostSource: String, CaseIterable, Sendable {
    case opening
    case receipt
    case manual

    public var displayName: String {
        switch self {
        case .opening: return "Saldo awal"
        case .receipt: return "Pembelian"
        case .manual: return "Input manual"
        }
    }
}

/// Movement kinds that this story can write. Sale and void rows arrive with the
/// checkout story; the schema already accepts them so old history stays
/// readable.
public enum StockMovementKind: String, CaseIterable, Sendable {
    case opening
    case receipt
    case count
    case sale
    case void

    public var displayName: String {
        switch self {
        case .opening: return "Saldo awal"
        case .receipt: return "Barang masuk"
        case .count: return "Koreksi hitung"
        case .sale: return "Penjualan"
        case .void: return "Pembatalan"
        }
    }
}

/// Which products a catalog query returns.
public enum ProductActivityFilter: Sendable {
    case active
    case archived
    case all
}

/// Catalog list query: an optional text search plus an activity filter.
public struct ProductQuery: Sendable {
    /// Matched against the product name and its active barcodes. Empty means
    /// no search.
    public var search: String
    public var filter: ProductActivityFilter

    public init(search: String = "", filter: ProductActivityFilter = .active) {
        self.search = search
        self.filter = filter
    }
}

/// One row of the product list (D06).
public struct ProductSummary: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var sellingPrice: Money
    public var balance: Quantity
    public var baseUnitLabel: String
    /// Smallest sellable step of the base unit, needed to add one step to a cart.
    public var baseIncrement: Quantity
    public var isActive: Bool
    public var barcode: String?

    public init(
        id: UUID,
        name: String,
        sellingPrice: Money,
        balance: Quantity,
        baseUnitLabel: String,
        baseIncrement: Quantity,
        isActive: Bool,
        barcode: String?
    ) {
        self.id = id
        self.name = name
        self.sellingPrice = sellingPrice
        self.balance = balance
        self.baseUnitLabel = baseUnitLabel
        self.baseIncrement = baseIncrement
        self.isActive = isActive
        self.barcode = barcode
    }
}

/// A full product record (D08).
public struct Product: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var category: String?
    public var baseUnitLabel: String
    /// Smallest sellable step in base thousandths, minimum 1000.
    public var baseIncrement: Quantity
    public var sellingPrice: Money
    public var lastCost: Money?
    public var costSource: CostSource?
    public var balance: Quantity
    public var barcode: String?
    public var isActive: Bool
    public var hasMovements: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var archivedAt: Date?

    public init(
        id: UUID,
        name: String,
        category: String?,
        baseUnitLabel: String,
        baseIncrement: Quantity,
        sellingPrice: Money,
        lastCost: Money?,
        costSource: CostSource?,
        balance: Quantity,
        barcode: String?,
        isActive: Bool,
        hasMovements: Bool,
        createdAt: Date,
        updatedAt: Date,
        archivedAt: Date?
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.baseUnitLabel = baseUnitLabel
        self.baseIncrement = baseIncrement
        self.sellingPrice = sellingPrice
        self.lastCost = lastCost
        self.costSource = costSource
        self.balance = balance
        self.barcode = barcode
        self.isActive = isActive
        self.hasMovements = hasMovements
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.archivedAt = archivedAt
    }
}

/// One row of a product's stock history (D08).
public struct StockMovement: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: StockMovementKind
    public var quantityDelta: Quantity
    public var balanceBefore: Quantity
    public var balanceAfter: Quantity
    public var occurredAt: Date
    public var unitCost: Money?
    public var supplier: String?
    public var reason: String?
    public var sourceReference: String?

    public init(
        id: UUID,
        kind: StockMovementKind,
        quantityDelta: Quantity,
        balanceBefore: Quantity,
        balanceAfter: Quantity,
        occurredAt: Date,
        unitCost: Money?,
        supplier: String?,
        reason: String?,
        sourceReference: String?
    ) {
        self.id = id
        self.kind = kind
        self.quantityDelta = quantityDelta
        self.balanceBefore = balanceBefore
        self.balanceAfter = balanceAfter
        self.occurredAt = occurredAt
        self.unitCost = unitCost
        self.supplier = supplier
        self.reason = reason
        self.sourceReference = sourceReference
    }
}

/// Values collected by D07 before the repository writes them.
public struct ProductDraft: Sendable {
    /// `nil` creates a product; an id updates that product.
    public var id: UUID?
    public var name: String
    public var category: String?
    public var baseUnitLabel: String
    public var baseIncrement: Quantity
    public var sellingPriceRupiah: Int64
    /// A trimmed barcode, or `nil` when the product has none.
    public var barcode: String?
    /// Opening balance. Only used when creating; ignored on update.
    public var openingQuantity: Quantity?
    /// Opening cost per base unit. Only meaningful with an opening balance.
    public var openingCostRupiah: Int64?
    /// Last recorded cost per base unit, or `nil` when unknown.
    public var lastCostRupiah: Int64?
    public var costSource: CostSource?

    public init(
        id: UUID? = nil,
        name: String,
        category: String? = nil,
        baseUnitLabel: String,
        baseIncrement: Quantity = .one,
        sellingPriceRupiah: Int64,
        barcode: String? = nil,
        openingQuantity: Quantity? = nil,
        openingCostRupiah: Int64? = nil,
        lastCostRupiah: Int64? = nil,
        costSource: CostSource? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.baseUnitLabel = baseUnitLabel
        self.baseIncrement = baseIncrement
        self.sellingPriceRupiah = sellingPriceRupiah
        self.barcode = barcode
        self.openingQuantity = openingQuantity
        self.openingCostRupiah = openingCostRupiah
        self.lastCostRupiah = lastCostRupiah
        self.costSource = costSource
    }
}
