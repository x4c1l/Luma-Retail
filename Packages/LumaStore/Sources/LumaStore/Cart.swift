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
    /// Selling price per base unit, snapshotted when the line was added.
    public var unitPrice: Money
    public var quantity: Quantity
    /// Smallest sellable step of this product, live.
    public var increment: Quantity
    /// Unit price × quantity, rounded half-up (Technical Requirements §3).
    public var lineGross: Money
    /// Current recorded balance. Informational only; the cart never blocks on it.
    public var balance: Quantity
    /// The product was archived after this line was added.
    public var isProductArchived: Bool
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
        increment: Quantity,
        lineGross: Money,
        balance: Quantity,
        isProductArchived: Bool,
        position: Int
    ) {
        self.id = id
        self.productID = productID
        self.productUnitID = productUnitID
        self.productName = productName
        self.unitLabel = unitLabel
        self.unitPrice = unitPrice
        self.quantity = quantity
        self.increment = increment
        self.lineGross = lineGross
        self.balance = balance
        self.isProductArchived = isProductArchived
        self.position = position
    }
}

/// The local cart draft: at most one per store, restored on launch.
public struct CartDraft: Equatable, Sendable, Identifiable {
    /// Stable while the draft row exists. A fresh value when the cart is empty
    /// and nothing has been written yet.
    public var id: UUID
    public var updatedAt: Date
    public var lines: [CartLine]
    /// Sum of the line gross values.
    public var subtotal: Money
    /// Amount due. Equals the subtotal in this story: discount and tax arrive
    /// in later stories (3.1 and 4.x).
    public var total: Money

    public init(
        id: UUID,
        updatedAt: Date,
        lines: [CartLine],
        subtotal: Money,
        total: Money
    ) {
        self.id = id
        self.updatedAt = updatedAt
        self.lines = lines
        self.subtotal = subtotal
        self.total = total
    }

    public var isEmpty: Bool { lines.isEmpty }
    public var itemCount: Int { lines.count }
    /// Total base quantity across the lines, in thousandths.
    public var totalQuantityThousandths: Int64 {
        lines.reduce(0) { $0 + $1.quantity.thousandths }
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
