import Foundation
import LumaDomain

/// How a paid sale was settled (SAL-04).
public enum PaymentMethod: String, CaseIterable, Equatable, Sendable {
    case cash
    case qris

    public var displayName: String {
        switch self {
        case .cash: return "Tunai"
        case .qris: return "QRIS"
        }
    }
}

/// Paid or reversed. Voiding arrives in a later story.
public enum SaleStatus: String, Equatable, Sendable {
    case paid
    case voided
}

/// One saved sale line. Name, unit, price and gross are snapshots taken when the
/// sale was committed, so a later product edit never rewrites history.
public struct SaleLine: Equatable, Sendable, Identifiable {
    public var id: UUID
    /// `nil` once the product has been removed; the snapshot keeps the line.
    public var productID: UUID?
    public var productUnitID: UUID?
    public var productName: String
    public var unitLabel: String
    /// Sold base quantity in thousandths, always positive.
    public var quantity: Quantity
    /// Snapshotted selling price per base unit.
    public var unitPrice: Money
    /// Unit price × quantity, rounded half-up.
    public var lineGross: Money
    /// Last recorded cost at commit, when one was known.
    public var unitCost: Money?
    /// Display order, oldest first.
    public var position: Int

    public init(
        id: UUID,
        productID: UUID?,
        productUnitID: UUID?,
        productName: String,
        unitLabel: String,
        quantity: Quantity,
        unitPrice: Money,
        lineGross: Money,
        unitCost: Money?,
        position: Int
    ) {
        self.id = id
        self.productID = productID
        self.productUnitID = productUnitID
        self.productName = productName
        self.unitLabel = unitLabel
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.lineGross = lineGross
        self.unitCost = unitCost
        self.position = position
    }
}

/// The settlement for one sale. A zero-total sale is saved with no method and a
/// zero amount; QRIS always carries the manual confirmation time.
public struct Payment: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var saleID: UUID
    /// `nil` only for a zero-total sale.
    public var method: PaymentMethod?
    public var amount: Money
    public var occurredAt: Date
    /// Set for QRIS: the moment the owner confirmed receipt.
    public var confirmedAt: Date?

    public init(
        id: UUID,
        saleID: UUID,
        method: PaymentMethod?,
        amount: Money,
        occurredAt: Date,
        confirmedAt: Date?
    ) {
        self.id = id
        self.saleID = saleID
        self.method = method
        self.amount = amount
        self.occurredAt = occurredAt
        self.confirmedAt = confirmedAt
    }
}

/// One committed sale with its lines and settlement.
public struct Sale: Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Human-readable, sequential per shop and business day: `LR-YYYYMMDD-0001`.
    public var reference: String
    /// Idempotency key supplied by the checkout screen.
    public var checkoutID: UUID
    public var occurredAt: Date
    /// Store-local business date, `yyyy-MM-dd`.
    public var businessDate: String
    public var subtotal: Money
    public var total: Money
    public var status: SaleStatus
    public var lines: [SaleLine]
    public var payment: Payment

    public init(
        id: UUID,
        reference: String,
        checkoutID: UUID,
        occurredAt: Date,
        businessDate: String,
        subtotal: Money,
        total: Money,
        status: SaleStatus,
        lines: [SaleLine],
        payment: Payment
    ) {
        self.id = id
        self.reference = reference
        self.checkoutID = checkoutID
        self.occurredAt = occurredAt
        self.businessDate = businessDate
        self.subtotal = subtotal
        self.total = total
        self.status = status
        self.lines = lines
        self.payment = payment
    }
}

/// One checkout attempt. Reuse the same `checkoutID` for a retry so a commit
/// that already happened is returned instead of repeated.
public struct CheckoutRequest: Equatable, Sendable {
    public var checkoutID: UUID
    /// Required when the total is above zero; must be `nil` for a zero total.
    public var method: PaymentMethod?
    /// QRIS only: when the owner confirmed receipt. Cash leaves it `nil`.
    public var confirmedAt: Date?

    public init(
        checkoutID: UUID,
        method: PaymentMethod?,
        confirmedAt: Date? = nil
    ) {
        self.checkoutID = checkoutID
        self.method = method
        self.confirmedAt = confirmedAt
    }
}
