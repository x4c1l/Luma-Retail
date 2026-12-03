import Foundation
import LumaDomain

// Stock receiving and count correction (STK-01, STK-02, STK-03).
//
// Both writes run inside one `BEGIN IMMEDIATE` and hand the balance update plus
// the movement insert to `StockWriter.apply`, the same function the opening
// balance and the sale path use. A throw rolls the pair back, so a movement
// row never exists without the balance it describes.
extension LumaStore {
    // MARK: - STK-01 goods receipt

    public func receiveStock(_ request: StockReceiptRequest) async throws -> StockMovement {
        try connection.withWriteTransaction {
            guard let product = try Self.readProduct(
                request.productID,
                connection: connection
            ) else {
                throw StoreError.productNotFound
            }
            guard product.isActive else {
                throw StoreError.invalidValue(
                    "Pulihkan produk dari arsip sebelum menerima stoknya."
                )
            }
            guard let unit = try Self.readUnit(id: request.unitID, connection: connection),
                  unit.productID == product.id else {
                throw StoreError.unitNotFound
            }
            guard unit.isActive else {
                throw StoreError.invalidValue(
                    "Satuan \(unit.label) diarsipkan, jadi tidak bisa dipakai menerima stok."
                )
            }

            // Whole alternative units, base quantities on the selling increment,
            // and nothing that cannot be stored exactly.
            let rule = UnitMath.Rule(
                factorThousandths: unit.factor.thousandths,
                isBase: unit.isBase,
                baseIncrementThousandths: product.baseIncrement.thousandths
            )
            let baseQuantity: Int64
            do {
                baseQuantity = try UnitMath.validatedQuantity(
                    request.quantityThousandths,
                    rule: rule
                )
            } catch let error as UnitError {
                throw Self.storeError(
                    for: error,
                    rule: rule,
                    unitLabel: unit.label,
                    verb: "diterima"
                )
            }
            guard baseQuantity <= Quantity.maximumMagnitude else {
                throw StoreError.invalidValue("Kuantitas terlalu besar.")
            }

            let now = Date()
            let eventAt = request.occurredAt ?? now
            let supplier = try ProductValidator.normalizedSupplier(request.supplier)
            let reference = try ProductValidator.normalizedReference(
                request.sourceReference
            )

            let costPerBase: Int64?
            if let costPerUnit = request.costPerUnitRupiah {
                _ = try ProductValidator.validatedCost(costPerUnit)
                let perBase = try StockWriter.perBaseUnitCost(
                    costPerUnitRupiah: costPerUnit,
                    factorThousandths: unit.factor.thousandths
                )
                costPerBase = perBase
                let update = try connection.prepare("""
                    UPDATE product
                    SET last_cost_rupiah = ?, cost_source = 'receipt', updated_at_ms = ?
                    WHERE id = ?
                    """)
                try update.bindInt64(perBase, at: 1)
                try update.bindInt64(now.epochMilliseconds, at: 2)
                try update.bindText(product.id.uuidString, at: 3)
                try update.run()
            } else {
                // No cost typed: the last known buying cost survives, and the
                // movement still records which cost the goods are carried at.
                costPerBase = try Self.lastReceiptCost(
                    productID: product.id,
                    connection: connection
                )?.rupiah ?? product.lastCost?.rupiah
            }

            return try StockWriter.apply(
                connection,
                productID: product.id,
                kind: .receipt,
                deltaThousandths: baseQuantity,
                eventAt: eventAt,
                writtenAt: now,
                unitCostRupiah: costPerBase,
                supplier: supplier,
                reason: nil,
                sourceReference: reference
            )
        }
    }

    // MARK: - STK-02 count correction

    public func correctStockCount(
        _ request: StockCountRequest
    ) async throws -> StockMovement? {
        try connection.withWriteTransaction { () throws -> StockMovement? in
            guard let product = try Self.readProduct(
                request.productID,
                connection: connection
            ) else {
                throw StoreError.productNotFound
            }
            guard product.isActive else {
                throw StoreError.invalidValue(
                    "Pulihkan produk dari arsip sebelum mengoreksi stoknya."
                )
            }
            guard request.countedThousandths >= 0 else {
                throw StoreError.invalidValue("Saldo hasil hitung tidak boleh negatif.")
            }
            guard request.countedThousandths <= Quantity.maximumMagnitude else {
                throw StoreError.invalidValue("Saldo hasil hitung terlalu besar.")
            }
            let reason = try ProductValidator.normalizedReason(request.reason)

            let current = try StockWriter.currentBalance(
                productID: product.id,
                connection: connection
            )
            if let expected = request.expectedThousandths, expected != current {
                // A sale or a receipt landed while the sheet was open. The owner
                // recounts instead of overwriting that movement (D11).
                throw StoreError.stockChangedSinceCount
            }

            let (delta, overflow) = request.countedThousandths.subtractingReportingOverflow(
                current
            )
            guard !overflow else {
                throw StoreError.invalidValue("Stok melewati batas angka.")
            }
            guard delta != 0 else {
                // The count matched: nothing to post, no movement row.
                return nil
            }

            let now = Date()
            return try StockWriter.apply(
                connection,
                productID: product.id,
                kind: .count,
                deltaThousandths: delta,
                eventAt: request.occurredAt ?? now,
                writtenAt: now,
                unitCostRupiah: nil,
                supplier: nil,
                reason: reason,
                sourceReference: nil
            )
        }
    }

    // MARK: - STK-03 reads

    public func productsWithNegativeBalance() async throws -> [ProductSummary] {
        let statement = try connection.prepare("""
            SELECT p.id, p.name, u.selling_price_rupiah,
                   b.quantity_thousandths, u.label, u.id,
                   p.base_increment_thousandths, p.is_active,
                   (SELECT bc.text FROM barcode bc
                    WHERE bc.product_id = p.id AND bc.is_active = 1 LIMIT 1)
            FROM product p
            JOIN product_unit u ON u.product_id = p.id AND u.is_base = 1
            JOIN stock_balance b ON b.product_id = p.id
            WHERE p.is_active = 1 AND b.quantity_thousandths < 0
            ORDER BY p.name COLLATE NOCASE, p.id
            """)

        var result: [ProductSummary] = []
        while try statement.step() {
            guard let rawID = statement.columnText(0), let id = UUID(uuidString: rawID) else {
                continue
            }
            result.append(ProductSummary(
                id: id,
                name: statement.columnText(1) ?? "",
                sellingPrice: Money(rupiah: statement.columnInt64(2)),
                balance: Quantity(thousandths: statement.columnInt64(3)),
                baseUnitID: try Self.requireUUID(statement.columnText(5)),
                baseUnitLabel: statement.columnText(4) ?? "",
                baseIncrement: Quantity(thousandths: statement.columnInt64(6)),
                isActive: statement.columnInt64(7) == 1,
                barcode: statement.columnText(8)
            ))
        }
        return result
    }

    public func lastReceiptCost(productID: UUID) async throws -> Money? {
        try Self.lastReceiptCost(productID: productID, connection: connection)
    }

    /// Newest receipt that carried a cost, by event time then rowid.
    static func lastReceiptCost(
        productID: UUID,
        connection: SQLiteConnection
    ) throws -> Money? {
        let statement = try connection.prepare("""
            SELECT unit_cost_rupiah
            FROM stock_movement
            WHERE product_id = ? AND kind = 'receipt' AND unit_cost_rupiah IS NOT NULL
            ORDER BY event_at_ms DESC, rowid DESC
            LIMIT 1
            """)
        try statement.bindText(productID.uuidString, at: 1)
        guard try statement.step(), !statement.isNull(0) else { return nil }
        return Money(rupiah: statement.columnInt64(0))
    }
}
