import CSQLite
import Foundation
import LumaDomain

// Catalog implementation of `ProductStore` on the single `LumaStore` writer.
// Every multi-statement operation runs inside one `BEGIN IMMEDIATE`, which is
// what makes the barcode uniqueness checks safe: no second writer can race
// between the check and the write.
extension LumaStore {
    // MARK: - Queries

    public func listProducts(_ query: ProductQuery) async throws -> [ProductSummary] {
        let search = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        var sql = """
            SELECT p.id, p.name, u.selling_price_rupiah,
                   COALESCE(b.quantity_thousandths, 0), u.label, u.id,
                   p.base_increment_thousandths, p.is_active,
                   (SELECT bc.text FROM barcode bc
                    WHERE bc.product_id = p.id AND bc.is_active = 1 LIMIT 1)
            FROM product p
            JOIN product_unit u ON u.product_id = p.id AND u.is_base = 1
            LEFT JOIN stock_balance b ON b.product_id = p.id
            WHERE \(Self.activityCondition(query.filter))
            """
        var pattern: String?
        if !search.isEmpty {
            pattern = Self.likePattern(search)
            sql += " AND (p.search_key LIKE ? ESCAPE '\\'"
            sql += " OR EXISTS (SELECT 1 FROM barcode bc"
            sql += " WHERE bc.product_id = p.id AND bc.text LIKE ? ESCAPE '\\'"
            sql += " AND (bc.is_active = 1 OR p.is_active = 0)))"
        }
        sql += " ORDER BY p.name COLLATE NOCASE, p.id"

        let statement = try connection.prepare(sql)
        if let pattern {
            try statement.bindText(pattern, at: 1)
            try statement.bindText(pattern, at: 2)
        }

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

    public func product(id: UUID) async throws -> Product? {
        try Self.readProduct(id, connection: connection)
    }

    public func stockMovements(productID: UUID) async throws -> [StockMovement] {
        let statement = try connection.prepare("""
            SELECT id, kind, quantity_delta_thousandths, balance_before_thousandths,
                   balance_after_thousandths, event_at_ms, unit_cost_rupiah,
                   supplier, reason, source_reference
            FROM stock_movement
            WHERE product_id = ?
            ORDER BY event_at_ms, rowid
            """)
        try statement.bindText(productID.uuidString, at: 1)

        var movements: [StockMovement] = []
        while try statement.step() {
            guard let rawID = statement.columnText(0), let id = UUID(uuidString: rawID) else {
                continue
            }
            let kind = StockMovementKind(rawValue: statement.columnText(1) ?? "") ?? .receipt
            let cost = statement.isNull(6) ? nil : Money(rupiah: statement.columnInt64(6))
            movements.append(StockMovement(
                id: id,
                kind: kind,
                quantityDelta: Quantity(thousandths: statement.columnInt64(2)),
                balanceBefore: Quantity(thousandths: statement.columnInt64(3)),
                balanceAfter: Quantity(thousandths: statement.columnInt64(4)),
                occurredAt: Date(epochMilliseconds: statement.columnInt64(5)),
                unitCost: cost,
                supplier: statement.columnText(7),
                reason: statement.columnText(8),
                sourceReference: statement.columnText(9)
            ))
        }
        return movements
    }

    // MARK: - Writes

    public func createProduct(_ draft: ProductDraft) async throws -> Product {
        let productID = try connection.withWriteTransaction { () throws -> UUID in
            let shopID = try currentShopIdentifier()
            let values = try ProductValidator.normalize(draft)
            let productID = draft.id ?? UUID()
            let now = Date()

            let insertProduct = try connection.prepare("""
                INSERT INTO product (
                    id, shop_id, name, search_key, is_active, category,
                    base_increment_thousandths, last_cost_rupiah, cost_source,
                    created_at_ms, updated_at_ms, archived_at_ms
                ) VALUES (?, ?, ?, ?, 1, ?, ?, ?, ?, ?, ?, NULL)
                """)
            try bindProductValues(insertProduct, values: values, shopID: shopID, id: productID, now: now)
            try insertProduct.run()

            try insertBaseUnit(
                productID: productID,
                unitID: values.baseUnitID,
                label: values.baseUnitLabel,
                priceRupiah: values.sellingPriceRupiah,
                now: now
            )
            try storeBarcode(
                productID: productID,
                shopID: shopID,
                barcode: values.barcode,
                unitID: values.baseUnitID,
                isActive: true,
                now: now
            )
            try writeOpeningBalance(productID: productID, opening: values.opening, now: now)
            return productID
        }
        return try Self.requireProduct(productID, connection: connection)
    }

    public func updateProduct(_ draft: ProductDraft) async throws -> Product {
        guard let productID = draft.id else {
            throw StoreError.invalidValue("Produk baru disimpan lewat tambah produk.")
        }
        try connection.withWriteTransaction {
            let shopID = try currentShopIdentifier()
            let values = try ProductValidator.normalize(draft)

            let existing = try Self.readProduct(productID, connection: connection)
            guard let existing else {
                throw StoreError.productNotFound
            }
            guard existing.isActive else {
                throw StoreError.invalidValue(
                    "Pulihkan produk dari arsip sebelum mengubahnya."
                )
            }

            if values.baseIncrement != existing.baseIncrement {
                // An open cart line keeps the old step. Changing the increment
                // would leave that line off-step until the owner retypes it, so
                // the edit is refused while a line exists.
                try Self.requireNoCartLines(productID: productID, connection: connection)
            }
            if values.baseUnitLabel != existing.baseUnitLabel
                || values.baseIncrement != existing.baseIncrement {
                try Self.requireNoMovements(productID: productID, connection: connection)
            }

            let update = try connection.prepare("""
                UPDATE product
                SET name = ?, search_key = ?, category = ?,
                    base_increment_thousandths = ?, last_cost_rupiah = ?,
                    cost_source = ?, updated_at_ms = ?
                WHERE id = ?
                """)
            try update.bindText(values.name, at: 1)
            try update.bindText(ProductValidator.searchKey(for: values.name), at: 2)
            try update.bindOptionalText(values.category, at: 3)
            try update.bindInt64(values.baseIncrement.thousandths, at: 4)
            try update.bindOptionalInt64(values.lastCostRupiah, at: 5)
            try update.bindOptionalText(values.costSource?.rawValue, at: 6)
            try update.bindInt64(Date().epochMilliseconds, at: 7)
            try update.bindText(productID.uuidString, at: 8)
            try update.run()

            let updateUnit = try connection.prepare("""
                UPDATE product_unit
                SET label = ?, selling_price_rupiah = ?, updated_at_ms = ?
                WHERE product_id = ? AND is_base = 1
                """)
            try updateUnit.bindText(values.baseUnitLabel, at: 1)
            try updateUnit.bindInt64(values.sellingPriceRupiah, at: 2)
            try updateUnit.bindInt64(Date().epochMilliseconds, at: 3)
            try updateUnit.bindText(productID.uuidString, at: 4)
            try updateUnit.run()

            let baseUnitID = try Self.baseUnitIdentifier(
                productID: productID,
                connection: connection
            )
            try storeBarcode(
                productID: productID,
                shopID: shopID,
                barcode: values.barcode,
                unitID: baseUnitID,
                isActive: true,
                now: Date()
            )
        }
        return try Self.requireProduct(productID, connection: connection)
    }

    public func archiveProduct(id: UUID) async throws {
        try connection.withWriteTransaction {
            let now = Date()
            let update = try connection.prepare("""
                UPDATE product
                SET is_active = 0, archived_at_ms = ?, updated_at_ms = ?
                WHERE id = ?
                """)
            try update.bindInt64(now.epochMilliseconds, at: 1)
            try update.bindInt64(now.epochMilliseconds, at: 2)
            try update.bindText(id.uuidString, at: 3)
            try update.run()
            guard update.changes == 1 else {
                throw StoreError.productNotFound
            }

            let deactivate = try connection.prepare(
                "UPDATE barcode SET is_active = 0 WHERE product_id = ?"
            )
            try deactivate.bindText(id.uuidString, at: 1)
            try deactivate.run()
        }
    }

    public func restoreProduct(id: UUID) async throws {
        try connection.withWriteTransaction {
            let product = try Self.readProduct(id, connection: connection)
            guard let product else {
                throw StoreError.productNotFound
            }
            guard !product.isActive else { return }

            let update = try connection.prepare("""
                UPDATE product
                SET is_active = 1, archived_at_ms = NULL, updated_at_ms = ?
                WHERE id = ?
                """)
            try update.bindInt64(Date().epochMilliseconds, at: 1)
            try update.bindText(id.uuidString, at: 2)
            try update.run()

            let code = try connection.prepare(
                "SELECT text FROM barcode WHERE product_id = ? LIMIT 1"
            )
            try code.bindText(id.uuidString, at: 1)
            let barcode = try code.step() ? code.columnText(0) : nil

            let reactivate = try connection.prepare(
                "UPDATE barcode SET is_active = 1 WHERE product_id = ?"
            )
            try reactivate.bindText(id.uuidString, at: 1)
            do {
                try reactivate.run()
            } catch let StoreError.sqlite(code, _) where (code & 0xFF) == SQLITE_CONSTRAINT {
                throw StoreError.duplicateBarcode(barcode ?? "")
            }
        }
    }

    // MARK: - Statement helpers

    func currentShopIdentifier() throws -> UUID {
        let statement = try connection.prepare("SELECT id FROM shop LIMIT 1")
        guard try statement.step(), let raw = statement.columnText(0) else {
            throw StoreError.shopNotConfigured
        }
        guard let id = UUID(uuidString: raw) else {
            throw StoreError.invalidValue("Toko tersimpan tidak memiliki UUID yang valid.")
        }
        return id
    }

    private static func requireNoCartLines(
        productID: UUID,
        connection: SQLiteConnection
    ) throws {
        let statement = try connection.prepare(
            "SELECT count(*) FROM cart_line WHERE product_id = ?"
        )
        try statement.bindText(productID.uuidString, at: 1)
        guard try statement.step(), statement.columnInt64(0) == 0 else {
            throw StoreError.incrementLockedByCart
        }
    }

    private func bindProductValues(
        _ statement: SQLiteStatement,
        values: NormalizedProduct,
        shopID: UUID,
        id: UUID,
        now: Date
    ) throws {
        try statement.bindText(id.uuidString, at: 1)
        try statement.bindText(shopID.uuidString, at: 2)
        try statement.bindText(values.name, at: 3)
        try statement.bindText(ProductValidator.searchKey(for: values.name), at: 4)
        try statement.bindOptionalText(values.category, at: 5)
        try statement.bindInt64(values.baseIncrement.thousandths, at: 6)
        try statement.bindOptionalInt64(values.lastCostRupiah, at: 7)
        try statement.bindOptionalText(values.costSource?.rawValue, at: 8)
        try statement.bindInt64(now.epochMilliseconds, at: 9)
        try statement.bindInt64(now.epochMilliseconds, at: 10)
    }

    private func insertBaseUnit(
        productID: UUID,
        unitID: UUID,
        label: String,
        priceRupiah: Int64,
        now: Date
    ) throws {
        let insert = try connection.prepare("""
            INSERT INTO product_unit (
                id, product_id, label, factor_thousandths, is_base,
                selling_price_rupiah, is_active, created_at_ms, updated_at_ms
            ) VALUES (?, ?, ?, 1000, 1, ?, 1, ?, ?)
            """)
        try insert.bindText(unitID.uuidString, at: 1)
        try insert.bindText(productID.uuidString, at: 2)
        try insert.bindText(label, at: 3)
        try insert.bindInt64(priceRupiah, at: 4)
        try insert.bindInt64(now.epochMilliseconds, at: 5)
        try insert.bindInt64(now.epochMilliseconds, at: 6)
        try insert.run()
    }

    /// Keeps exactly one barcode row per product and moves it to `isActive`
    /// with the product. Archiving leaves the row inactive so a later restore
    /// can take the code back, and the partial unique index keeps the code
    /// free for another active product meanwhile.
    private func storeBarcode(
        productID: UUID,
        shopID: UUID,
        barcode: String?,
        unitID: UUID,
        isActive: Bool,
        now: Date
    ) throws {
        let existing = try connection.prepare(
            "SELECT id FROM barcode WHERE product_id = ? LIMIT 1"
        )
        try existing.bindText(productID.uuidString, at: 1)
        let rowID: UUID? = try existing.step()
            ? existing.columnText(0).flatMap(UUID.init(uuidString:))
            : nil

        guard let barcode else {
            if rowID != nil {
                let delete = try connection.prepare("DELETE FROM barcode WHERE product_id = ?")
                try delete.bindText(productID.uuidString, at: 1)
                try delete.run()
            }
            return
        }

        if let rowID {
            let update = try connection.prepare("""
                UPDATE barcode
                SET text = ?, product_unit_id = ?, is_active = ?, format = NULL
                WHERE id = ?
                """)
            try update.bindText(barcode, at: 1)
            try update.bindText(unitID.uuidString, at: 2)
            try update.bindInt64(isActive ? 1 : 0, at: 3)
            try update.bindText(rowID.uuidString, at: 4)
            do {
                try update.run()
            } catch let StoreError.sqlite(code, _) where (code & 0xFF) == SQLITE_CONSTRAINT {
                throw StoreError.duplicateBarcode(barcode)
            }
            return
        }

        let insert = try connection.prepare("""
            INSERT INTO barcode (
                id, shop_id, product_id, product_unit_id, text, is_active,
                format, created_at_ms
            ) VALUES (?, ?, ?, ?, ?, ?, NULL, ?)
            """)
        try insert.bindText(UUID().uuidString, at: 1)
        try insert.bindText(shopID.uuidString, at: 2)
        try insert.bindText(productID.uuidString, at: 3)
        try insert.bindText(unitID.uuidString, at: 4)
        try insert.bindText(barcode, at: 5)
        try insert.bindInt64(isActive ? 1 : 0, at: 6)
        try insert.bindInt64(now.epochMilliseconds, at: 7)
        do {
            try insert.run()
        } catch let StoreError.sqlite(code, _) where (code & 0xFF) == SQLITE_CONSTRAINT {
            throw StoreError.duplicateBarcode(barcode)
        }
    }

    private func writeOpeningBalance(productID: UUID, opening: (quantity: Quantity, cost: Money?)?, now: Date) throws {
        let quantity = opening?.quantity ?? .zero
        let balance = try connection.prepare("""
            INSERT INTO stock_balance (product_id, quantity_thousandths, updated_at_ms)
            VALUES (?, ?, ?)
            ON CONFLICT(product_id) DO UPDATE SET
                quantity_thousandths = excluded.quantity_thousandths,
                updated_at_ms = excluded.updated_at_ms
            """)
        try balance.bindText(productID.uuidString, at: 1)
        try balance.bindInt64(quantity.thousandths, at: 2)
        try balance.bindInt64(now.epochMilliseconds, at: 3)
        try balance.run()

        guard let opening, !opening.quantity.isZero else { return }

        let movement = try connection.prepare("""
            INSERT INTO stock_movement (
                id, product_id, kind, quantity_delta_thousandths,
                balance_before_thousandths, balance_after_thousandths,
                event_at_ms, unit_cost_rupiah, supplier, reason, source_reference
            ) VALUES (?, ?, 'opening', ?, 0, ?, ?, ?, NULL, NULL, 'Saldo awal')
            """)
        try movement.bindText(UUID().uuidString, at: 1)
        try movement.bindText(productID.uuidString, at: 2)
        try movement.bindInt64(opening.quantity.thousandths, at: 3)
        try movement.bindInt64(opening.quantity.thousandths, at: 4)
        try movement.bindInt64(now.epochMilliseconds, at: 5)
        try movement.bindOptionalInt64(opening.cost?.rupiah, at: 6)
        try movement.run()
    }

    // MARK: - SQL pieces

    private static func activityCondition(_ filter: ProductActivityFilter) -> String {
        switch filter {
        case .active: return "p.is_active = 1"
        case .archived: return "p.is_active = 0"
        case .all: return "1"
        }
    }

    private static func likePattern(_ term: String) -> String {
        let escaped = term.lowercased()
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%" + escaped + "%"
    }

    static func requireUUID(_ raw: String?) throws -> UUID {
        guard let raw, let id = UUID(uuidString: raw) else {
            throw StoreError.invalidValue("Baris data tidak memiliki UUID yang valid.")
        }
        return id
    }

    private static func readProduct(
        _ id: UUID,
        connection: SQLiteConnection
    ) throws -> Product? {
        let statement = try connection.prepare("""
            SELECT p.id, p.name, p.category, p.base_increment_thousandths,
                   p.last_cost_rupiah, p.cost_source, p.is_active,
                   COALESCE(b.quantity_thousandths, 0),
                   u.label, u.selling_price_rupiah, u.id,
                   p.created_at_ms, p.updated_at_ms, p.archived_at_ms,
                   (SELECT bc.text FROM barcode bc
                    WHERE bc.product_id = p.id AND bc.is_active = 1 LIMIT 1),
                   EXISTS (SELECT 1 FROM stock_movement m WHERE m.product_id = p.id)
            FROM product p
            JOIN product_unit u ON u.product_id = p.id AND u.is_base = 1
            LEFT JOIN stock_balance b ON b.product_id = p.id
            WHERE p.id = ?
            """)
        try statement.bindText(id.uuidString, at: 1)
        guard try statement.step() else { return nil }
        return try makeProduct(from: statement)
    }

    private static func makeProduct(from statement: SQLiteStatement) throws -> Product {
        guard let rawID = statement.columnText(0), let id = UUID(uuidString: rawID) else {
            throw StoreError.invalidValue("Baris produk tidak memiliki UUID yang valid.")
        }
        let lastCost = statement.isNull(4) ? nil : Money(rupiah: statement.columnInt64(4))
        let costSource = statement.columnText(5).flatMap(CostSource.init(rawValue:))
        let increment = statement.columnInt64(3)
        return Product(
            id: id,
            name: statement.columnText(1) ?? "",
            category: statement.columnText(2),
            baseUnitID: try requireUUID(statement.columnText(10)),
            baseUnitLabel: statement.columnText(8) ?? "",
            baseIncrement: Quantity(thousandths: increment),
            sellingPrice: Money(rupiah: statement.columnInt64(9)),
            lastCost: lastCost,
            costSource: costSource,
            balance: Quantity(thousandths: statement.columnInt64(7)),
            barcode: statement.columnText(14),
            isActive: statement.columnInt64(6) == 1,
            hasMovements: statement.columnInt64(15) == 1,
            createdAt: Date(epochMilliseconds: statement.columnInt64(11)),
            updatedAt: Date(epochMilliseconds: statement.columnInt64(12)),
            archivedAt: statement.isNull(13)
                ? nil
                : Date(epochMilliseconds: statement.columnInt64(13))
        )
    }

    private static func requireProduct(
        _ id: UUID,
        connection: SQLiteConnection
    ) throws -> Product {
        guard let product = try readProduct(id, connection: connection) else {
            throw StoreError.productNotFound
        }
        return product
    }

    static func baseUnitIdentifier(
        productID: UUID,
        connection: SQLiteConnection
    ) throws -> UUID {
        let statement = try connection.prepare(
            "SELECT id FROM product_unit WHERE product_id = ? AND is_base = 1"
        )
        try statement.bindText(productID.uuidString, at: 1)
        guard try statement.step(),
              let raw = statement.columnText(0),
              let id = UUID(uuidString: raw) else {
            throw StoreError.productNotFound
        }
        return id
    }

    private static func requireNoMovements(
        productID: UUID,
        connection: SQLiteConnection
    ) throws {
        let statement = try connection.prepare(
            "SELECT EXISTS (SELECT 1 FROM stock_movement WHERE product_id = ?)"
        )
        try statement.bindText(productID.uuidString, at: 1)
        guard try statement.step(), statement.columnInt64(0) == 0 else {
            throw StoreError.invalidValue(
                "Satuan dasar tidak bisa diubah karena produk sudah punya riwayat stok."
            )
        }
    }
}

// MARK: - Normalized draft

/// Validated fields of an alternative unit (D09).
public struct NormalizedUnit {
    public var id: UUID
    public var label: String
    public var factor: Quantity
    public var sellingPriceRupiah: Int64?
    public var barcode: String?
}

/// Validated draft values shared by create and update.
struct NormalizedProduct {
    var name: String
    var category: String?
    var baseUnitLabel: String
    var baseIncrement: Quantity
    var sellingPriceRupiah: Int64
    var barcode: String?
    var lastCostRupiah: Int64?
    var costSource: CostSource?
    var opening: (quantity: Quantity, cost: Money?)?
    var baseUnitID: UUID
}

extension ProductValidator {
    static func normalize(_ draft: ProductDraft) throws -> NormalizedProduct {
        let name = try normalizedName(draft.name)
        let category = try normalizedCategory(draft.category)
        let unitLabel = try normalizedUnitLabel(draft.baseUnitLabel)
        let increment = try validatedIncrement(draft.baseIncrement)
        let price = try validatedPrice(draft.sellingPriceRupiah)
        let barcode = try normalizedBarcode(draft.barcode)
        let lastCost = try validatedCost(draft.lastCostRupiah)
        let opening = try validatedOpening(quantity: draft.openingQuantity, cost: draft.openingCostRupiah)

        // An explicit cost wins. Otherwise the opening cost is the first known
        // cost of the product (Technical Requirements §3).
        var lastCostRupiah = lastCost?.rupiah
        var costSource: CostSource? = lastCost == nil ? nil : (draft.costSource ?? .manual)
        if lastCostRupiah == nil, let openingCost = opening?.cost {
            lastCostRupiah = openingCost.rupiah
            costSource = .opening
        }

        return NormalizedProduct(
            name: name,
            category: category,
            baseUnitLabel: unitLabel,
            baseIncrement: increment,
            sellingPriceRupiah: price.rupiah,
            barcode: barcode,
            lastCostRupiah: lastCostRupiah,
            costSource: costSource,
            opening: opening,
            baseUnitID: UUID()
        )
    }
}
