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
    public var baseUnitID: UUID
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
        baseUnitID: UUID,
        baseUnitLabel: String,
        baseIncrement: Quantity,
        isActive: Bool,
        barcode: String?
    ) {
        self.id = id
        self.name = name
        self.sellingPrice = sellingPrice
        self.balance = balance
        self.baseUnitID = baseUnitID
        self.baseUnitLabel = baseUnitLabel
        self.baseIncrement = baseIncrement
        self.isActive = isActive
        self.barcode = barcode
    }
}

/// One unit a product can be sold in (D08, D09).
///
/// The base unit always has factor 1000 and exists for every product. An
/// alternative unit states how many base units it contains: `1 dus = 40
/// bungkus` stores `factor_thousandths = 40000`. A unit without a selling price
/// is kept for stock reference only and cannot be added to a sale.
public struct ProductUnit: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var productID: UUID
    public var label: String
    /// Base units per unit, in thousandths. 1000 is the base unit, 40000 is 40.
    public var factor: Quantity
    public var isBase: Bool
    /// Price per one of this unit. `nil` means the unit is not for sale.
    public var sellingPrice: Money?
    public var barcode: String?
    public var isActive: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID,
        productID: UUID,
        label: String,
        factor: Quantity,
        isBase: Bool,
        sellingPrice: Money?,
        barcode: String?,
        isActive: Bool,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.productID = productID
        self.label = label
        self.factor = factor
        self.isBase = isBase
        self.sellingPrice = sellingPrice
        self.barcode = barcode
        self.isActive = isActive
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// True when a new sale line can use this unit.
    public var isSellable: Bool {
        isActive && sellingPrice != nil
    }

    /// `1 dus = 40 bungkus`, or `nil` when the label is empty.
    public func equivalenceText(baseUnitLabel: String) -> String? {
        guard let amount = UnitMath.equivalenceText(factorThousandths: factor.thousandths) else {
            return nil
        }
        return "1 \(label) = \(amount) \(baseUnitLabel)"
    }
}

/// Values collected by D09 before the unit repository writes them.
public struct UnitDraft: Sendable {
    /// `nil` creates a unit; an id updates that unit.
    public var id: UUID?
    public var productID: UUID
    public var label: String
    /// Base units per unit, in thousandths.
    public var factor: Quantity
    /// Price per one of this unit; `nil` keeps the unit out of sales.
    public var sellingPriceRupiah: Int64?
    public var barcode: String?

    public init(
        id: UUID? = nil,
        productID: UUID,
        label: String,
        factor: Quantity,
        sellingPriceRupiah: Int64? = nil,
        barcode: String? = nil
    ) {
        self.id = id
        self.productID = productID
        self.label = label
        self.factor = factor
        self.sellingPriceRupiah = sellingPriceRupiah
        self.barcode = barcode
    }
}

/// A full product record (D08).
public struct Product: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var category: String?
    /// The base unit's row id, needed to sell in the base unit without a second
    /// lookup and to disable the base-unit change once history exists.
    public var baseUnitID: UUID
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
        baseUnitID: UUID,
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
        self.baseUnitID = baseUnitID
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
