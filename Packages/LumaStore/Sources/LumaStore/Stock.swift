import Foundation
import LumaDomain

/// One goods receipt (STK-01, D10).
///
/// The quantity is stated in the unit the owner typed: the base unit or an
/// active alternative unit. The store converts it with that unit's
/// `factor_thousandths`, so `1 dus` of 40 bungkus posts 40.000 base
/// thousandths. A quantity that cannot be represented exactly, or that
/// overflows, is an input error: a posted movement is never rounded.
public struct StockReceiptRequest: Equatable, Sendable {
    public var productID: UUID
    /// The unit the quantity is stated in.
    public var unitID: UUID
    /// Quantity in thousandths of `unitID`. Must be positive.
    public var quantityThousandths: Int64
    /// Buying price for one `unitID`, whole rupiah. `nil` keeps the last cost.
    public var costPerUnitRupiah: Int64?
    public var supplier: String?
    /// Optional reference, for example the delivery note number.
    public var sourceReference: String?
    /// When the goods arrived. `nil` means now.
    public var occurredAt: Date?

    public init(
        productID: UUID,
        unitID: UUID,
        quantityThousandths: Int64,
        costPerUnitRupiah: Int64? = nil,
        supplier: String? = nil,
        sourceReference: String? = nil,
        occurredAt: Date? = nil
    ) {
        self.productID = productID
        self.unitID = unitID
        self.quantityThousandths = quantityThousandths
        self.costPerUnitRupiah = costPerUnitRupiah
        self.supplier = supplier
        self.sourceReference = sourceReference
        self.occurredAt = occurredAt
    }
}

/// One stock-count correction (STK-02, D11).
///
/// The counted balance is stated in the base unit, zero or positive. The delta
/// against the stored balance is what gets posted, so a count can also close a
/// negative balance left by an oversold product. A count that matches moves
/// nothing.
public struct StockCountRequest: Equatable, Sendable {
    public var productID: UUID
    /// The balance the owner counted, in base thousandths. Zero or positive.
    public var countedThousandths: Int64
    /// Why the count differs. Required.
    public var reason: String
    /// The balance the form showed. When the stored balance has moved since
    /// then the write is refused, so the owner recounts instead of overwriting
    /// a sale that landed meanwhile.
    public var expectedThousandths: Int64?
    /// When the count was taken. `nil` means now.
    public var occurredAt: Date?

    public init(
        productID: UUID,
        countedThousandths: Int64,
        reason: String,
        expectedThousandths: Int64? = nil,
        occurredAt: Date? = nil
    ) {
        self.productID = productID
        self.countedThousandths = countedThousandths
        self.reason = reason
        self.expectedThousandths = expectedThousandths
        self.occurredAt = occurredAt
    }
}

/// The stock surface the product screens depend on (STK-01, STK-02, STK-03).
///
/// Writes return the movement they posted, because the screen shows the same
/// row the history will show. Reads never write.
public protocol StockStore: Sendable {
    /// Records goods coming in and returns the posted receipt movement.
    func receiveStock(_ request: StockReceiptRequest) async throws -> StockMovement
    /// Records a counted balance. Returns the movement, or `nil` when the count
    /// matched and nothing was posted.
    func correctStockCount(_ request: StockCountRequest) async throws -> StockMovement?
    /// Active products whose recorded balance is below zero. Epic 4 builds the
    /// warning screen on this list; 3-3 only provides the query.
    func productsWithNegativeBalance() async throws -> [ProductSummary]
    /// Buying cost per base unit from the newest receipt that carried a cost,
    /// or `nil` when no receipt ever did.
    func lastReceiptCost(productID: UUID) async throws -> Money?
}

/// The only writer of `stock_balance` and `stock_movement` (STK-01..STK-03).
///
/// Every stock change in the app calls this: opening balance, receipt, count
/// correction, sale and void. The caller owns the `BEGIN IMMEDIATE`, so the
/// balance update and the movement row commit together or not at all. The one
/// write outside this type is the zero balance row a fresh product gets at
/// creation, which records no movement because nothing moved.
enum StockWriter {
    /// Posts one movement and moves the balance by the same delta.
    ///
    /// The balance may go negative: selling above the recorded balance is
    /// allowed (STK-01), and a later count can close it.
    static func apply(
        _ connection: SQLiteConnection,
        productID: UUID,
        kind: StockMovementKind,
        deltaThousandths: Int64,
        eventAt: Date,
        writtenAt: Date,
        unitCostRupiah: Int64?,
        supplier: String?,
        reason: String?,
        sourceReference: String?
    ) throws -> StockMovement {
        let before = try currentBalance(productID: productID, connection: connection)
        let (after, overflow) = before.addingReportingOverflow(deltaThousandths)
        guard !overflow else {
            throw StoreError.invalidValue("Stok melewati batas angka.")
        }

        let balance = try connection.prepare("""
            INSERT INTO stock_balance (product_id, quantity_thousandths, updated_at_ms)
            VALUES (?, ?, ?)
            ON CONFLICT(product_id) DO UPDATE SET
                quantity_thousandths = excluded.quantity_thousandths,
                updated_at_ms = excluded.updated_at_ms
            """)
        try balance.bindText(productID.uuidString, at: 1)
        try balance.bindInt64(after, at: 2)
        try balance.bindInt64(writtenAt.epochMilliseconds, at: 3)
        try balance.run()

        let id = UUID()
        let movement = try connection.prepare("""
            INSERT INTO stock_movement (
                id, product_id, kind, quantity_delta_thousandths,
                balance_before_thousandths, balance_after_thousandths,
                event_at_ms, unit_cost_rupiah, supplier, reason, source_reference
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """)
        try movement.bindText(id.uuidString, at: 1)
        try movement.bindText(productID.uuidString, at: 2)
        try movement.bindText(kind.rawValue, at: 3)
        try movement.bindInt64(deltaThousandths, at: 4)
        try movement.bindInt64(before, at: 5)
        try movement.bindInt64(after, at: 6)
        try movement.bindInt64(eventAt.epochMilliseconds, at: 7)
        try movement.bindOptionalInt64(unitCostRupiah, at: 8)
        try movement.bindOptionalText(supplier, at: 9)
        try movement.bindOptionalText(reason, at: 10)
        try movement.bindOptionalText(sourceReference, at: 11)
        try movement.run()

        return StockMovement(
            id: id,
            kind: kind,
            quantityDelta: Quantity(thousandths: deltaThousandths),
            balanceBefore: Quantity(thousandths: before),
            balanceAfter: Quantity(thousandths: after),
            occurredAt: eventAt,
            unitCost: unitCostRupiah.map { Money(rupiah: $0) },
            supplier: supplier,
            reason: reason,
            sourceReference: sourceReference
        )
    }

    /// The recorded balance, or zero when the product has no row yet.
    static func currentBalance(
        productID: UUID,
        connection: SQLiteConnection
    ) throws -> Int64 {
        let statement = try connection.prepare(
            "SELECT quantity_thousandths FROM stock_balance WHERE product_id = ?"
        )
        try statement.bindText(productID.uuidString, at: 1)
        return try statement.step() ? statement.columnInt64(0) : 0
    }

    /// Cost per base unit for a cost stated per `factorThousandths` unit,
    /// rounded half-up once.
    ///
    /// `Rp120.000` per dus of 40 bungkus is `Rp3.000` per bungkus. When the
    /// factor does not divide evenly the remainder is rounded half-up here and
    /// only the whole-rupiah result is stored (Technical Requirements §3).
    static func perBaseUnitCost(
        costPerUnitRupiah: Int64,
        factorThousandths: Int64
    ) throws -> Int64 {
        guard costPerUnitRupiah >= 0 else {
            throw StoreError.invalidValue("Biaya tidak boleh negatif.")
        }
        guard factorThousandths > 0 else {
            throw StoreError.invalidValue("Faktor satuan harus lebih dari nol.")
        }
        let (scaled, overflow) = costPerUnitRupiah.multipliedReportingOverflow(
            by: UnitMath.thousandthsPerUnit
        )
        guard !overflow else {
            throw StoreError.invalidValue("Biaya terlalu besar.")
        }
        return divideHalfUp(scaled, by: factorThousandths)
    }

    /// Half-up integer division for a non-negative numerator.
    ///
    /// `remainder >= denominator - remainder` is the overflow-safe form of
    /// `remainder * 2 >= denominator`.
    static func divideHalfUp(_ numerator: Int64, by denominator: Int64) -> Int64 {
        let quotient = numerator / denominator
        let remainder = numerator % denominator
        guard remainder != 0 else { return quotient }
        return remainder >= denominator - remainder ? quotient + 1 : quotient
    }
}
