import Foundation
import LumaDomain

/// One line of the local cart draft (D14).
///
/// The price is the snapshot taken when the line was created. The name, unit
/// label, increment, balance and archive state are read live from the catalog so
/// the screen stays honest after edits.
public struct CartLine: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var productID: UUID
    public var productUnitID: UUID
    public var productName: String
    public var unitLabel: String
    /// Selling price per one of `unitLabel`, snapshotted when the line was added.
    public var unitPrice: Money
    /// Quantity in the selected unit, in thousandths of that unit.
    public var quantity: Quantity
    /// Base units per selected unit, in thousandths: 1000 for the base unit,
    /// 40000 for `1 dus = 40 bungkus`.
    public var factor: Quantity
    /// Stock this line books: quantity × factor ÷ 1000, computed exactly.
    public var baseQuantity: Quantity
    /// Smallest sellable step in the selected unit, live. One whole unit for an
    /// alternative unit, the product's base increment for the base unit.
    public var increment: Quantity
    /// Unit price × quantity, rounded half-up (Technical Requirements §3).
    public var lineGross: Money
    /// This line's share of the transaction discount, from the largest
    /// remainder allocation over the saved line order (SAL-02).
    public var allocatedDiscount: Money
    /// Current recorded balance. Informational only; the cart never blocks on it.
    public var balance: Quantity
    /// The product was archived after this line was added.
    public var isProductArchived: Bool
    /// Units this product can be sold in, base first. Empty while the product
    /// still has only its base unit, which is when D14 shows no picker.
    public var availableUnits: [ProductUnit]
    /// Display order, oldest first.
    public var position: Int

    public init(
        id: UUID,
        productID: UUID,
        productUnitID: UUID,
        productName: String,
        unitLabel: String,
        unitPrice: Money,
        quantity: Quantity,
        factor: Quantity,
        baseQuantity: Quantity,
        increment: Quantity,
        lineGross: Money,
        allocatedDiscount: Money = .zero,
        balance: Quantity,
        isProductArchived: Bool,
        availableUnits: [ProductUnit] = [],
        position: Int
    ) {
        self.id = id
        self.productID = productID
        self.productUnitID = productUnitID
        self.productName = productName
        self.unitLabel = unitLabel
        self.unitPrice = unitPrice
        self.quantity = quantity
        self.factor = factor
        self.baseQuantity = baseQuantity
        self.increment = increment
        self.lineGross = lineGross
        self.allocatedDiscount = allocatedDiscount
        self.balance = balance
        self.isProductArchived = isProductArchived
        self.availableUnits = availableUnits
        self.position = position
    }
}

/// Why an open cart needs the owner to look again before paying (LR-3.1).
///
/// A product price or the shop PPN setting can change while a cart is open.
/// The cart keeps the totals the cashier already saw and reports the change
/// here instead of silently repricing a sale mid-review.
public struct CartReview: Equatable, Sendable {
    /// Names of the lines whose catalog price no longer matches the snapshot.
    public var repricedLineNames: [String]
    /// The shop PPN setting differs from the one this cart was priced with.
    public var taxChanged: Bool

    public init(repricedLineNames: [String] = [], taxChanged: Bool = false) {
        self.repricedLineNames = repricedLineNames
        self.taxChanged = taxChanged
    }

    public var needsReview: Bool {
        !repricedLineNames.isEmpty || taxChanged
    }

    /// Indonesian one-liner for D14, or `nil` when nothing changed.
    public var message: String? {
        guard needsReview else { return nil }
        var parts: [String] = []
        if !repricedLineNames.isEmpty {
            parts.append("Harga berubah untuk \(repricedLineNames.joined(separator: ", ")).")
        }
        if taxChanged {
            parts.append("Setelan PPN berubah.")
        }
        parts.append("Periksa ulang lalu konfirmasi total sebelum dibayar.")
        return parts.joined(separator: " ")
    }
}

/// The local cart draft: at most one per store, restored on launch.
public struct CartDraft: Equatable, Sendable, Identifiable {
    /// Stable while the draft row exists. A fresh value when the cart is empty
    /// and nothing has been written yet.
    public var id: UUID
    public var updatedAt: Date
    public var lines: [CartLine]
    /// Sum of the line gross values, before discount.
    public var subtotal: Money
    /// The transaction discount selected on D15.
    public var discount: Discount
    /// Rupiah removed by `discount`.
    public var discountAmount: Money
    /// PPN rate this cart is priced with. Zero means PPN is off.
    public var taxRateBasisPoints: Int
    /// `subtotal - discountAmount`.
    public var taxBase: Money
    /// PPN on `taxBase`.
    public var taxAmount: Money
    /// `taxBase + taxAmount`.
    public var total: Money
    /// What changed since this cart was priced, if anything.
    public var review: CartReview
    /// True only on the draft returned by a write that dropped a nominal
    /// discount because it no longer fit the subtotal (LR-3.1 QA S1).
    ///
    /// It is a one-shot signal for the screen that made the change, not stored
    /// state: a plain read always reports `false`, so a relaunch never shows a
    /// notice about a discount that is already gone.
    public var discountDropped: Bool = false

    public init(
        id: UUID,
        updatedAt: Date,
        lines: [CartLine],
        subtotal: Money,
        discount: Discount = .none,
        discountAmount: Money = .zero,
        taxRateBasisPoints: Int = 0,
        taxBase: Money? = nil,
        taxAmount: Money = .zero,
        total: Money,
        review: CartReview = CartReview(),
        discountDropped: Bool = false
    ) {
        self.id = id
        self.updatedAt = updatedAt
        self.lines = lines
        self.subtotal = subtotal
        self.discount = discount
        self.discountAmount = discountAmount
        self.taxRateBasisPoints = taxRateBasisPoints
        self.taxBase = taxBase ?? subtotal
        self.taxAmount = taxAmount
        self.total = total
        self.review = review
        self.discountDropped = discountDropped
    }

    /// True when PPN is part of this cart's total.
    public var isTaxed: Bool { taxRateBasisPoints > 0 }

    public var isEmpty: Bool { lines.isEmpty }
    public var itemCount: Int { lines.count }
    /// Total stock the lines book, in base thousandths.
    ///
    /// Summing `quantity` would add bungkus to dus, so the sum is over the base
    /// quantity each line reserves: `2 bungkus + 1 dus` is 42 000.
    public var totalQuantityThousandths: Int64 {
        lines.reduce(0) { $0 + $1.baseQuantity.thousandths }
    }

    /// The draft after a committed checkout: no lines, zero totals, same draft
    /// id. Used when the sale is already committed but the follow-up cart read
    /// fails, so the screen can show the saved sale instead of an error.
    public static func emptied(id: UUID, updatedAt: Date) -> CartDraft {
        CartDraft(
            id: id,
            updatedAt: updatedAt,
            lines: [],
            subtotal: .zero,
            total: .zero
        )
    }
}
