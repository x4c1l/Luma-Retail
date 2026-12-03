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

/// Paid or fully voided. A void is recorded in `sale_void` and flips this
/// status; the sale and its payment row stay as the audit trail (SAL-06).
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
    /// Base units per sold unit, in thousandths: 1000 for the base unit. Stored
    /// with the line so `2 dus` still reads as two boxes after the unit changes.
    public var unitFactor: Quantity
    /// Snapshotted selling price per one of `unitLabel`.
    public var unitPrice: Money
    /// Unit price × quantity, rounded half-up.
    public var lineGross: Money
    /// This line's share of the transaction discount, allocated by gross with
    /// the largest remainder and the stored line order (SAL-02).
    public var allocatedDiscount: Money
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
        unitFactor: Quantity = .one,
        unitPrice: Money,
        lineGross: Money,
        allocatedDiscount: Money = .zero,
        unitCost: Money?,
        position: Int
    ) {
        self.id = id
        self.productID = productID
        self.productUnitID = productUnitID
        self.productName = productName
        self.unitLabel = unitLabel
        self.quantity = quantity
        self.unitFactor = unitFactor
        self.unitPrice = unitPrice
        self.lineGross = lineGross
        self.allocatedDiscount = allocatedDiscount
        self.unitCost = unitCost
        self.position = position
    }

    /// The quantity as the receipt shows it, in `unitLabel`.
    ///
    /// A stored line is always exact, so this only falls back to the base
    /// quantity for a row written by a future or broken writer.
    public var displayQuantity: Quantity {
        (try? UnitMath.unitQuantity(
            baseThousandths: quantity.thousandths,
            factorThousandths: unitFactor.thousandths
        )).map { Quantity(thousandths: $0) } ?? quantity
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
    /// Sum of the line gross values, before any discount.
    public var subtotal: Money
    /// The discount selection applied, kept so a reprint can label it.
    public var discount: Discount
    /// Rupiah removed by `discount`.
    public var discountAmount: Money
    /// PPN rate used at commit; zero means the sale was recorded without PPN.
    public var taxRateBasisPoints: Int
    /// `subtotal - discountAmount`.
    public var taxBase: Money
    /// PPN on `taxBase`.
    public var taxAmount: Money
    /// `taxBase + taxAmount`. Always equals `payment.amount`.
    public var total: Money
    public var status: SaleStatus
    /// Shop name captured at checkout. A later rename never rewrites it.
    public var shopName: String
    /// Receipt header captured at checkout. A later template edit never rewrites it.
    public var receiptHeader: String
    /// Receipt footer captured at checkout. A later template edit never rewrites it.
    public var receiptFooter: String
    public var lines: [SaleLine]
    public var payment: Payment
    /// The recorded void, or `nil` while the sale is paid.
    public var void: SaleVoid?

    public init(
        id: UUID,
        reference: String,
        checkoutID: UUID,
        occurredAt: Date,
        businessDate: String,
        subtotal: Money,
        discount: Discount,
        discountAmount: Money,
        taxRateBasisPoints: Int,
        taxBase: Money,
        taxAmount: Money,
        total: Money,
        status: SaleStatus,
        shopName: String,
        receiptHeader: String,
        receiptFooter: String,
        lines: [SaleLine],
        payment: Payment,
        void: SaleVoid? = nil
    ) {
        self.id = id
        self.reference = reference
        self.checkoutID = checkoutID
        self.occurredAt = occurredAt
        self.businessDate = businessDate
        self.subtotal = subtotal
        self.discount = discount
        self.discountAmount = discountAmount
        self.taxRateBasisPoints = taxRateBasisPoints
        self.taxBase = taxBase
        self.taxAmount = taxAmount
        self.total = total
        self.status = status
        self.shopName = shopName
        self.receiptHeader = receiptHeader
        self.receiptFooter = receiptFooter
        self.lines = lines
        self.payment = payment
        self.void = void
    }
}

extension Sale {
    /// True only when a discount stood on this sale (D17 shows the row then).
    public var hasDiscount: Bool {
        discountAmount.rupiah > 0
    }

    /// True once the sale was fully voided (D17 and D20 show the marker then).
    public var isVoided: Bool {
        status == .voided
    }

    /// True only when PPN stood on this sale (D17 shows the row then).
    public var hasTax: Bool {
        taxAmount.rupiah > 0
    }
}

/// One row of the Penjualan list (D20): enough to identify and open a receipt,
/// without loading every line.
public struct SaleSummary: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var reference: String
    public var occurredAt: Date
    public var total: Money
    /// `nil` only for a zero-total sale.
    public var method: PaymentMethod?
    public var status: SaleStatus
    /// Short real-line summary for recent activity rows (e.g. `Mi Goreng, Beras 0,5 kg`),
    /// loaded from `sale_line` snapshots. `nil` when constructed without line context.
    public var itemSummary: String?

    public init(
        id: UUID,
        reference: String,
        occurredAt: Date,
        total: Money,
        method: PaymentMethod?,
        status: SaleStatus,
        itemSummary: String? = nil
    ) {
        self.id = id
        self.reference = reference
        self.occurredAt = occurredAt
        self.total = total
        self.method = method
        self.status = status
        self.itemSummary = itemSummary
    }
}

/// One recorded full void of a paid sale (SAL-06).
///
/// The sale keeps its original money, lines and payment; this row is the audit
/// note that says who cancelled it, why and when. One row per sale, and one row
/// per operation key, so a retried request returns the record instead of voiding
/// twice.
public struct SaleVoid: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var saleID: UUID
    /// Idempotency key supplied by the void screen.
    public var operationKey: UUID
    /// Why the owner cancelled it. Trimmed, never empty.
    public var reason: String
    /// When the void was recorded.
    public var voidedAt: Date
    /// Store-local posting date of the void, `yyyy-MM-dd`. Separate from the
    /// sale's own `businessDate` so a void the next morning is not booked into
    /// yesterday.
    public var businessDate: String

    public init(
        id: UUID,
        saleID: UUID,
        operationKey: UUID,
        reason: String,
        voidedAt: Date,
        businessDate: String
    ) {
        self.id = id
        self.saleID = saleID
        self.operationKey = operationKey
        self.reason = reason
        self.voidedAt = voidedAt
        self.businessDate = businessDate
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

/// One full-void attempt (SAL-06, D18).
///
/// Reuse the same `operationKey` for a retry so a void that already committed
/// comes back as the recorded void instead of a second cancellation.
public struct VoidSaleRequest: Equatable, Sendable {
    public var saleID: UUID
    public var operationKey: UUID
    /// Why the owner cancels. Required after trimming.
    public var reason: String
    /// When the void happened. `nil` means now.
    public var voidedAt: Date?

    public init(
        saleID: UUID,
        operationKey: UUID,
        reason: String,
        voidedAt: Date? = nil
    ) {
        self.saleID = saleID
        self.operationKey = operationKey
        self.reason = reason
        self.voidedAt = voidedAt
    }
}
