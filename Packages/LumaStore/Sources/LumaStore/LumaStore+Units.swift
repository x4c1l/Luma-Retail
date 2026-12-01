import CSQLite
import Foundation
import LumaDomain

// Unit management for the product screens (CAT-03, D07–D09).
//
// Every write runs inside one `BEGIN IMMEDIATE`, so the duplicate-label check
// and the insert cannot race. The base unit is created with the product and is
// never edited here: its label, price and increment belong to D07.
extension LumaStore {
    // MARK: - Reads

    public func units(productID: UUID) async throws -> [ProductUnit] {
        try Self.readUnits(productID: productID, connection: connection)
    }

    public func unit(id: UUID) async throws -> ProductUnit? {
        try Self.readUnit(id: id, connection: connection)
    }

    // MARK: - Writes

    public func createUnit(_ draft: UnitDraft) async throws -> ProductUnit {
        let unitID = try connection.withWriteTransaction { () throws -> UUID in
            let now = Date()
            let shopID = try currentShopIdentifier()
            let values = try ProductValidator.normalizedUnit(draft)
            try Self.requireActiveProduct(draft.productID, connection: connection)
            try Self.requireNoUnitLabel(
                values.label,
                productID: draft.productID,
                except: nil,
                connection: connection
            )

            let insert = try connection.prepare("""
                INSERT INTO product_unit (
                    id, product_id, label, factor_thousandths, is_base,
                    selling_price_rupiah, is_active, created_at_ms, updated_at_ms
                ) VALUES (?, ?, ?, ?, 0, ?, 1, ?, ?)
                """)
            try insert.bindText(values.id.uuidString, at: 1)
            try insert.bindText(draft.productID.uuidString, at: 2)
            try insert.bindText(values.label, at: 3)
            try insert.bindInt64(values.factor.thousandths, at: 4)
            try insert.bindOptionalInt64(values.sellingPriceRupiah, at: 5)
            try insert.bindInt64(now.epochMilliseconds, at: 6)
            try insert.bindInt64(now.epochMilliseconds, at: 7)
            try insert.run()

            if let barcode = values.barcode {
                try Self.insertUnitBarcode(
                    unitID: values.id,
                    shopID: shopID,
                    productID: draft.productID,
                    barcode: barcode,
                    now: now,
                    connection: connection
                )
            }
            return values.id
        }
        return try Self.requireUnit(unitID, connection: connection)
    }

    public func updateUnit(_ draft: UnitDraft) async throws -> ProductUnit {
        guard let unitID = draft.id else {
            throw StoreError.invalidValue("Satuan baru disimpan lewat tambah satuan.")
        }
        try connection.withWriteTransaction {
            guard let existing = try Self.readUnit(id: unitID, connection: connection) else {
                throw StoreError.unitNotFound
            }
            guard !existing.isBase else {
                throw StoreError.invalidValue(
                    "Satuan dasar diubah lewat edit produk, bukan dari daftar satuan."
                )
            }
            guard existing.productID == draft.productID else {
                throw StoreError.unitNotFound
            }
            let now = Date()
            let shopID = try currentShopIdentifier()
            let values = try ProductValidator.normalizedUnit(draft)
            try Self.requireActiveProduct(draft.productID, connection: connection)
            try Self.requireNoUnitLabel(
                values.label,
                productID: draft.productID,
                except: unitID,
                connection: connection
            )
            if values.factor != existing.factor {
                // A cart line stores its quantity in this unit and is paid with
                // the factor stored here. Rewriting it under the open cart
                // would silently change the stock the sale books.
                try Self.requireNoCartUnitLines(unitID: unitID, connection: connection)
            }
            if values.sellingPriceRupiah == nil {
                // Clearing the price hides the unit from new sales. A line that
                // already uses it would lose its price at the next repricing,
                // so the unit is protected until the cart lets go of it.
                try Self.requireNoCartUnitLines(unitID: unitID, connection: connection)
            }

            let update = try connection.prepare("""
                UPDATE product_unit
                SET label = ?, factor_thousandths = ?, selling_price_rupiah = ?,
                    updated_at_ms = ?
                WHERE id = ?
                """)
            try update.bindText(values.label, at: 1)
            try update.bindInt64(values.factor.thousandths, at: 2)
            try update.bindOptionalInt64(values.sellingPriceRupiah, at: 3)
            try update.bindInt64(now.epochMilliseconds, at: 4)
            try update.bindText(unitID.uuidString, at: 5)
            try update.run()
            guard update.changes == 1 else {
                throw StoreError.unitNotFound
            }

            try Self.replaceUnitBarcode(
                unitID: unitID,
                shopID: shopID,
                productID: draft.productID,
                barcode: values.barcode,
                now: now,
                connection: connection
            )
        }
        return try Self.requireUnit(unitID, connection: connection)
    }

    public func archiveUnit(id: UUID) async throws {
        try connection.withWriteTransaction {
            guard let existing = try Self.readUnit(id: id, connection: connection) else {
                throw StoreError.unitNotFound
            }
            guard !existing.isBase else {
                throw StoreError.invalidValue("Satuan dasar tidak bisa diarsipkan.")
            }
            guard existing.isActive else { return }
            try Self.requireNoCartUnitLines(unitID: id, connection: connection)

            let now = Date()
            let update = try connection.prepare("""
                UPDATE product_unit SET is_active = 0, updated_at_ms = ? WHERE id = ?
                """)
            try update.bindInt64(now.epochMilliseconds, at: 1)
            try update.bindText(id.uuidString, at: 2)
            try update.run()

            let barcodes = try connection.prepare(
                "UPDATE barcode SET is_active = 0 WHERE product_unit_id = ?"
            )
            try barcodes.bindText(id.uuidString, at: 1)
            try barcodes.run()
        }
    }

    // MARK: - Queries

    static func readUnits(
        productID: UUID,
        connection: SQLiteConnection
    ) throws -> [ProductUnit] {
        let statement = try connection.prepare("""
            SELECT u.id, u.product_id, u.label, u.factor_thousandths, u.is_base,
                   u.selling_price_rupiah, u.is_active,
                   u.created_at_ms, u.updated_at_ms,
                   (SELECT bc.text FROM barcode bc
                    WHERE bc.product_unit_id = u.id AND bc.is_active = 1 LIMIT 1)
            FROM product_unit u
            WHERE u.product_id = ?
            ORDER BY u.is_base DESC, u.label COLLATE NOCASE, u.id
            """)
        try statement.bindText(productID.uuidString, at: 1)

        var units: [ProductUnit] = []
        while try statement.step() {
            if let unit = try makeUnit(from: statement, columnOffset: 0) {
                units.append(unit)
            }
        }
        return units
    }

    static func readUnit(
        id: UUID,
        connection: SQLiteConnection
    ) throws -> ProductUnit? {
        let statement = try connection.prepare("""
            SELECT u.id, u.product_id, u.label, u.factor_thousandths, u.is_base,
                   u.selling_price_rupiah, u.is_active,
                   u.created_at_ms, u.updated_at_ms,
                   (SELECT bc.text FROM barcode bc
                    WHERE bc.product_unit_id = u.id AND bc.is_active = 1 LIMIT 1)
            FROM product_unit u
            WHERE u.id = ?
            """)
        try statement.bindText(id.uuidString, at: 1)
        guard try statement.step() else { return nil }
        return try makeUnit(from: statement, columnOffset: 0)
    }

    private static func makeUnit(
        from statement: SQLiteStatement,
        columnOffset: Int
    ) throws -> ProductUnit? {
        let id = Int32(columnOffset)
        guard let rawID = statement.columnText(id),
              let unitID = UUID(uuidString: rawID),
              let rawProduct = statement.columnText(id + 1),
              let productID = UUID(uuidString: rawProduct) else {
            return nil
        }
        return ProductUnit(
            id: unitID,
            productID: productID,
            label: statement.columnText(id + 2) ?? "",
            factor: Quantity(thousandths: statement.columnInt64(id + 3)),
            isBase: statement.columnInt64(id + 4) == 1,
            sellingPrice: statement.isNull(id + 5)
                ? nil
                : Money(rupiah: statement.columnInt64(id + 5)),
            barcode: statement.columnText(id + 9),
            isActive: statement.columnInt64(id + 6) == 1,
            createdAt: Date(epochMilliseconds: statement.columnInt64(id + 7)),
            updatedAt: Date(epochMilliseconds: statement.columnInt64(id + 8))
        )
    }

    // MARK: - Statement helpers

    private static func requireActiveProduct(
        _ productID: UUID,
        connection: SQLiteConnection
    ) throws {
        let statement = try connection.prepare("SELECT is_active FROM product WHERE id = ?")
        try statement.bindText(productID.uuidString, at: 1)
        guard try statement.step() else {
            throw StoreError.productNotFound
        }
        guard statement.columnInt64(0) == 1 else {
            throw StoreError.invalidValue("Pulihkan produk dari arsip sebelum mengubah satuannya.")
        }
    }

    private static func requireNoUnitLabel(
        _ label: String,
        productID: UUID,
        except unitID: UUID?,
        connection: SQLiteConnection
    ) throws {
        var sql = "SELECT u.label FROM product_unit u WHERE u.product_id = ?"
        if unitID != nil {
            sql += " AND u.id <> ?"
        }
        sql += " AND u.label = ? COLLATE NOCASE LIMIT 1"
        let statement = try connection.prepare(sql)
        try statement.bindText(productID.uuidString, at: 1)
        var index: Int32 = 2
        if let unitID {
            try statement.bindText(unitID.uuidString, at: index)
            index += 1
        }
        try statement.bindText(label, at: index)
        if try statement.step() {
            throw StoreError.duplicateUnitLabel(label)
        }
    }

    /// True when any cart line sells this unit, which blocks archiving it or
    /// changing its factor.
    static func unitHasCartLines(unitID: UUID, connection: SQLiteConnection) throws -> Bool {
        let statement = try connection.prepare(
            "SELECT EXISTS (SELECT 1 FROM cart_line WHERE product_unit_id = ?)"
        )
        try statement.bindText(unitID.uuidString, at: 1)
        guard try statement.step() else { return false }
        return statement.columnInt64(0) == 1
    }

    private static func requireNoCartUnitLines(
        unitID: UUID,
        connection: SQLiteConnection
    ) throws {
        guard try unitHasCartLines(unitID: unitID, connection: connection) else { return }
        throw StoreError.unitInUseByCart
    }

    private static func insertUnitBarcode(
        unitID: UUID,
        shopID: UUID,
        productID: UUID,
        barcode: String,
        now: Date,
        connection: SQLiteConnection
    ) throws {
        let insert = try connection.prepare("""
            INSERT INTO barcode (
                id, shop_id, product_id, product_unit_id, text, is_active,
                format, created_at_ms
            ) VALUES (?, ?, ?, ?, ?, 1, NULL, ?)
            """)
        try insert.bindText(UUID().uuidString, at: 1)
        try insert.bindText(shopID.uuidString, at: 2)
        try insert.bindText(productID.uuidString, at: 3)
        try insert.bindText(unitID.uuidString, at: 4)
        try insert.bindText(barcode, at: 5)
        try insert.bindInt64(now.epochMilliseconds, at: 6)
        do {
            try insert.run()
        } catch let StoreError.sqlite(code, _) where (code & 0xFF) == SQLITE_CONSTRAINT {
            throw StoreError.duplicateBarcode(barcode)
        }
    }

    private static func replaceUnitBarcode(
        unitID: UUID,
        shopID: UUID,
        productID: UUID,
        barcode: String?,
        now: Date,
        connection: SQLiteConnection
    ) throws {
        let existing = try connection.prepare("""
            SELECT id FROM barcode WHERE product_unit_id = ? LIMIT 1
            """)
        try existing.bindText(unitID.uuidString, at: 1)
        let rowID: UUID? = try existing.step()
            ? existing.columnText(0).flatMap(UUID.init(uuidString:))
            : nil

        guard let barcode else {
            if rowID != nil {
                let delete = try connection.prepare(
                    "DELETE FROM barcode WHERE product_unit_id = ?"
                )
                try delete.bindText(unitID.uuidString, at: 1)
                try delete.run()
            }
            return
        }

        if let rowID {
            let update = try connection.prepare("""
                UPDATE barcode SET text = ?, is_active = 1, format = NULL WHERE id = ?
                """)
            try update.bindText(barcode, at: 1)
            try update.bindText(rowID.uuidString, at: 2)
            do {
                try update.run()
            } catch let StoreError.sqlite(code, _) where (code & 0xFF) == SQLITE_CONSTRAINT {
                throw StoreError.duplicateBarcode(barcode)
            }
            return
        }

        try insertUnitBarcode(
            unitID: unitID,
            shopID: shopID,
            productID: productID,
            barcode: barcode,
            now: now,
            connection: connection
        )
    }

    private static func requireUnit(
        _ id: UUID,
        connection: SQLiteConnection
    ) throws -> ProductUnit {
        guard let unit = try readUnit(id: id, connection: connection) else {
            throw StoreError.unitNotFound
        }
        return unit
    }
}
