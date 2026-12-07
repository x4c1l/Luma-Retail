import Foundation
import LumaDomain

/// What a scanned or typed code resolves to (CAT-02, SCN-01).
///
/// The camera layer only produces text; this lookup decides the meaning, so the
/// decision stays testable without a camera.
public enum BarcodeMatch: Equatable, Sendable {
    /// An active product holds this code.
    case active(ProductSummary)
    /// The code belongs to an archived product. It must not be sold until the
    /// product is restored.
    case archived(ProductSummary)
    /// No product in this shop holds the code.
    case unknown
}

/// The specific `product_unit` row linked to a matched `barcode` entry (`barcode.product_unit_id`).
///
/// A barcode on the base unit adds `product.baseIncrement` (preserving fractional
/// steps such as `0,5 kg`), while a barcode on an alternative unit (such as `Dus`)
/// adds one whole unit (`1000` thousandths) at that unit's selling price (CAT-03, SCN-01).
public struct BarcodeLinkedUnit: Equatable, Sendable {
    public var id: UUID
    public var label: String
    /// Base units per unit, in thousandths (`1000` for base unit, `40000` for `1 dus = 40 bungkus`).
    public var factor: Quantity
    public var isBase: Bool
    /// Selling price per one of this unit; `nil` when kept for stock reference only.
    public var sellingPrice: Money?
    /// True when both the unit row and its barcode mapping are active.
    public var isActive: Bool
    /// Quantity added to the cart by one deliberate `.sale` scan of this barcode.
    public var saleStep: Quantity

    public init(
        id: UUID,
        label: String,
        factor: Quantity,
        isBase: Bool,
        sellingPrice: Money?,
        isActive: Bool,
        saleStep: Quantity
    ) {
        self.id = id
        self.label = label
        self.factor = factor
        self.isBase = isBase
        self.sellingPrice = sellingPrice
        self.isActive = isActive
        self.saleStep = saleStep
    }

    public var isSellable: Bool {
        isActive && sellingPrice != nil
    }
}

/// Outcome of adding a scanned linked unit to the open cart.
public enum ScanCartAddOutcome: Equatable, Sendable {
    case added(CartDraft)
    case failed(String)
}

/// Product and linked-unit resolution for D12 scanner flows (SCN-01, CAT-02, CAT-03).
public enum BarcodeScanMatch: Equatable, Sendable {
    /// Active product and the exact unit linked to the scanned barcode.
    case active(product: ProductSummary, linkedUnit: BarcodeLinkedUnit)
    /// The code belongs to an archived product.
    case archived(ProductSummary)
    /// No product in this shop holds the code.
    case unknown
}

/// Barcode lookup behind the scan screen.
///
/// `LumaStore` is the only conformance: the scan path reads through the single
/// connection and never writes.
public protocol BarcodeStore: Sendable {
    /// Resolves an exact barcode text to its product. Leading zeros are part of
    /// the text, never a number to parse. An active product wins over an
    /// archived one holding the same code.
    func matchBarcode(_ code: String) async throws -> BarcodeMatch

    /// Resolves an exact barcode text to both its product and the specific
    /// `product_unit` row linked on `barcode.product_unit_id`.
    func matchScanTarget(_ code: String) async throws -> BarcodeScanMatch
}

extension BarcodeStore {
    /// Default fallback deriving a base-unit `BarcodeScanMatch` from `matchBarcode`
    /// for any custom `BarcodeStore` test double that only implements `matchBarcode`.
    public func matchScanTarget(_ code: String) async throws -> BarcodeScanMatch {
        switch try await matchBarcode(code) {
        case .active(let product):
            return .active(
                product: product,
                linkedUnit: BarcodeLinkedUnit(
                    id: product.baseUnitID,
                    label: product.baseUnitLabel,
                    factor: .one,
                    isBase: true,
                    sellingPrice: product.sellingPrice,
                    isActive: product.isActive,
                    saleStep: product.baseIncrement
                )
            )
        case .archived(let product):
            return .archived(product)
        case .unknown:
            return .unknown
        }
    }
}
