import Foundation
import LumaDomain

// Cart implementation of `CartStore` on the single `LumaStore` writer.
//
// One draft row per shop and one line per product and unit are schema
// guarantees. Every mutation runs inside one `BEGIN IMMEDIATE`, so the merge of
// a repeated product and the draft timestamp cannot interleave with another
// writer. The cart never writes stock: adding a line reserves nothing.
extension LumaStore {
    // MARK: - Reads

    public func currentCart() async throws -> CartDraft {
        try Self.readCart(connection)
    }

    // MARK: - Writes

    public func addToCart(productID: UUID, quantityThousandths: Int64) async throws -> CartDraft {
        try connection.withWriteTransaction {
            let shopID = try currentShopIdentifier()
            let product = try Self.sellableProduct(productID, connection: connection)
            let quantity = try Self.validatedQuantity(
                quantityThousandths,
                increment: product.increment,
                unitLabel: product.unitLabel
            )
            let now = Date()
            let cartID = try ensureCartDraft(shopID: shopID, now: now)

            if let existing = try Self.findLine(
                cartID: cartID,
                productID: productID,
                unitID: product.unitID,
                connection: connection
            ) {
                let (sum, overflow) = existing.quantity.thousandths.addingReportingOverflow(
                    quantity.thousandths
                )
                guard !overflow, sum <= Quantity.maximumMagnitude else {
                    throw StoreError.invalidValue("Kuantitas terlalu besar.")
                }
                let update = try connection.prepare(
                    "UPDATE cart_line SET quantity_thousandths = ?, updated_at_ms = ? WHERE id = ?"
                )
                try update.bindInt64(sum, at: 1)
                try update.bindInt64(now.epochMilliseconds, at: 2)
                try update.bindText(existing.lineID.uuidString, at: 3)
                try update.run()
            } else {
                let position = try Self.nextPosition(cartID: cartID, connection: connection)
                let insert = try connection.prepare("""
                    INSERT INTO cart_line (
                        id, cart_id, product_id, product_unit_id,
                        quantity_thousandths, unit_price_rupiah, position,
                        created_at_ms, updated_at_ms
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """)
                try insert.bindText(UUID().uuidString, at: 1)
                try insert.bindText(cartID.uuidString, at: 2)
                try insert.bindText(productID.uuidString, at: 3)
                try insert.bindText(product.unitID.uuidString, at: 4)
                try insert.bindInt64(quantity.thousandths, at: 5)
                try insert.bindInt64(product.priceRupiah, at: 6)
                try insert.bindInt64(position, at: 7)
                try insert.bindInt64(now.epochMilliseconds, at: 8)
                try insert.bindInt64(now.epochMilliseconds, at: 9)
                try insert.run()
            }

            try touchCartDraft(cartID, now: now)
        }
        return try Self.readCart(connection)
    }

    public func setCartLineQuantity(
        lineID: UUID,
        quantityThousandths: Int64
    ) async throws -> CartDraft {
        try connection.withWriteTransaction {
            let context = try Self.lineContext(lineID, connection: connection)
            let quantity = try Self.validatedQuantity(
                quantityThousandths,
                increment: context.increment,
                unitLabel: context.unitLabel
            )
            let now = Date()
            let update = try connection.prepare(
                "UPDATE cart_line SET quantity_thousandths = ?, updated_at_ms = ? WHERE id = ?"
            )
            try update.bindInt64(quantity.thousandths, at: 1)
            try update.bindInt64(now.epochMilliseconds, at: 2)
            try update.bindText(lineID.uuidString, at: 3)
            try update.run()
            guard update.changes == 1 else {
                throw StoreError.cartLineNotFound
            }
            try touchCartDraft(context.cartID, now: now)
        }
        return try Self.readCart(connection)
    }

    public func removeCartLine(lineID: UUID) async throws -> CartDraft {
        try connection.withWriteTransaction {
            let context = try Self.lineContext(lineID, connection: connection)
            let delete = try connection.prepare("DELETE FROM cart_line WHERE id = ?")
            try delete.bindText(lineID.uuidString, at: 1)
            try delete.run()
            guard delete.changes == 1 else {
                throw StoreError.cartLineNotFound
            }
            try touchCartDraft(context.cartID, now: Date())
        }
        return try Self.readCart(connection)
    }

    public func clearCart() async throws -> CartDraft {
        try connection.withWriteTransaction {
            let draft = try connection.prepare("SELECT id FROM cart_draft LIMIT 1")
            guard try draft.step() else {
                return
            }
            let delete = try connection.prepare("DELETE FROM cart_line WHERE cart_id = ?")
            try delete.bindText(draft.columnText(0) ?? "", at: 1)
            try delete.run()
            if let raw = draft.columnText(0), let cartID = UUID(uuidString: raw) {
                try touchCartDraft(cartID, now: Date())
            }
        }
        return try Self.readCart(connection)
    }

    // MARK: - Draft row

    /// Returns the draft id, creating the single row on the first write.
    private func ensureCartDraft(shopID: UUID, now: Date) throws -> UUID {
        let existing = try connection.prepare("SELECT id FROM cart_draft LIMIT 1")
        if try existing.step(), let raw = existing.columnText(0), let id = UUID(uuidString: raw) {
            return id
        }
        let id = UUID()
        let insert = try connection.prepare("""
            INSERT INTO cart_draft (id, shop_id, created_at_ms, updated_at_ms)
            VALUES (?, ?, ?, ?)
            """)
        try insert.bindText(id.uuidString, at: 1)
        try insert.bindText(shopID.uuidString, at: 2)
        try insert.bindInt64(now.epochMilliseconds, at: 3)
        try insert.bindInt64(now.epochMilliseconds, at: 4)
        try insert.run()
        return id
    }

    private func touchCartDraft(_ cartID: UUID, now: Date) throws {
        let update = try connection.prepare(
            "UPDATE cart_draft SET updated_at_ms = ? WHERE id = ?"
        )
        try update.bindInt64(now.epochMilliseconds, at: 1)
        try update.bindText(cartID.uuidString, at: 2)
        try update.run()
    }

    // MARK: - Query helpers

    /// The draft with render-ready lines, or an empty draft when no row exists.
    private static func readCart(_ connection: SQLiteConnection) throws -> CartDraft {
        let head = try connection.prepare("SELECT id, updated_at_ms FROM cart_draft")
        guard try head.step(),
              let raw = head.columnText(0),
              let cartID = UUID(uuidString: raw) else {
            return CartDraft(
                id: UUID(),
                updatedAt: Date(),
                lines: [],
                subtotal: .zero,
                total: .zero
            )
        }

        let lines = try readLines(cartID: cartID, connection: connection)
        let totals = try cartTotals(for: lines)
        return CartDraft(
            id: cartID,
            updatedAt: Date(epochMilliseconds: head.columnInt64(1)),
            lines: lines,
            subtotal: totals.subtotal,
            total: totals.subtotal
        )
    }

    private static func readLines(
        cartID: UUID,
        connection: SQLiteConnection
    ) throws -> [CartLine] {
        let statement = try connection.prepare("""
            SELECT cl.id, cl.product_id, cl.product_unit_id,
                   cl.quantity_thousandths, cl.unit_price_rupiah, cl.position,
                   p.name, p.is_active, u.label, p.base_increment_thousandths,
                   COALESCE(sb.quantity_thousandths, 0)
            FROM cart_line cl
            JOIN product p ON p.id = cl.product_id
            JOIN product_unit u ON u.id = cl.product_unit_id
            LEFT JOIN stock_balance sb ON sb.product_id = cl.product_id
            WHERE cl.cart_id = ?
            ORDER BY cl.position, cl.id
            """)
        try statement.bindText(cartID.uuidString, at: 1)

        var lines: [CartLine] = []
        while try statement.step() {
            guard let rawLineID = statement.columnText(0),
                  let lineID = UUID(uuidString: rawLineID),
                  let rawProductID = statement.columnText(1),
                  let productID = UUID(uuidString: rawProductID),
                  let rawUnitID = statement.columnText(2),
                  let unitID = UUID(uuidString: rawUnitID) else {
                continue
            }
            lines.append(CartLine(
                id: lineID,
                productID: productID,
                productUnitID: unitID,
                productName: statement.columnText(6) ?? "",
                unitLabel: statement.columnText(8) ?? "",
                unitPrice: Money(rupiah: statement.columnInt64(4)),
                quantity: Quantity(thousandths: statement.columnInt64(3)),
                increment: Quantity(thousandths: statement.columnInt64(9)),
                lineGross: .zero,
                balance: Quantity(thousandths: statement.columnInt64(10)),
                isProductArchived: statement.columnInt64(7) == 0,
                position: Int(statement.columnInt64(5))
            ))
        }

        let totals = try cartTotals(for: lines)
        return zip(lines, totals.lineGross).map { line, gross in
            var copy = line
            copy.lineGross = gross
            return copy
        }
    }

    private static func cartTotals(for lines: [CartLine]) throws -> CartTotals {
        do {
            return try CartMath.totals(
                for: lines.map {
                    CartLineInput(
                        unitPriceRupiah: $0.unitPrice.rupiah,
                        quantityThousandths: $0.quantity.thousandths
                    )
                }
            )
        } catch {
            throw StoreError.invalidValue("Total keranjang melebihi batas.")
        }
    }

    private static func findLine(
        cartID: UUID,
        productID: UUID,
        unitID: UUID,
        connection: SQLiteConnection
    ) throws -> (lineID: UUID, quantity: Quantity)? {
        let statement = try connection.prepare("""
            SELECT id, quantity_thousandths FROM cart_line
            WHERE cart_id = ? AND product_id = ? AND product_unit_id = ?
            """)
        try statement.bindText(cartID.uuidString, at: 1)
        try statement.bindText(productID.uuidString, at: 2)
        try statement.bindText(unitID.uuidString, at: 3)
        guard try statement.step(),
              let raw = statement.columnText(0),
              let lineID = UUID(uuidString: raw) else {
            return nil
        }
        return (lineID, Quantity(thousandths: statement.columnInt64(1)))
    }

    private static func nextPosition(cartID: UUID, connection: SQLiteConnection) throws -> Int64 {
        let statement = try connection.prepare(
            "SELECT COALESCE(MAX(position), -1) + 1 FROM cart_line WHERE cart_id = ?"
        )
        try statement.bindText(cartID.uuidString, at: 1)
        guard try statement.step() else { return 0 }
        return statement.columnInt64(0)
    }

    private static func lineContext(
        _ lineID: UUID,
        connection: SQLiteConnection
    ) throws -> (cartID: UUID, increment: Quantity, unitLabel: String) {
        let statement = try connection.prepare("""
            SELECT cl.cart_id, p.base_increment_thousandths, u.label
            FROM cart_line cl
            JOIN product p ON p.id = cl.product_id
            JOIN product_unit u ON u.id = cl.product_unit_id
            WHERE cl.id = ?
            """)
        try statement.bindText(lineID.uuidString, at: 1)
        guard try statement.step(),
              let rawCart = statement.columnText(0),
              let cartID = UUID(uuidString: rawCart) else {
            throw StoreError.cartLineNotFound
        }
        return (
            cartID,
            Quantity(thousandths: statement.columnInt64(1)),
            statement.columnText(2) ?? ""
        )
    }

    // MARK: - Product lookup and validation

    private struct SellableProduct {
        var unitID: UUID
        var unitLabel: String
        var priceRupiah: Int64
        var increment: Quantity
    }

    private static func sellableProduct(
        _ productID: UUID,
        connection: SQLiteConnection
    ) throws -> SellableProduct {
        let product = try connection.prepare(
            "SELECT is_active FROM product WHERE id = ?"
        )
        try product.bindText(productID.uuidString, at: 1)
        guard try product.step() else {
            throw StoreError.productNotFound
        }
        guard product.columnInt64(0) == 1 else {
            throw StoreError.productNotSellable
        }

        let unit = try connection.prepare("""
            SELECT u.id, u.label, u.selling_price_rupiah, p.base_increment_thousandths
            FROM product p
            JOIN product_unit u ON u.product_id = p.id AND u.is_base = 1
            WHERE p.id = ? AND u.is_active = 1
            """)
        try unit.bindText(productID.uuidString, at: 1)
        guard try unit.step(),
              let rawUnit = unit.columnText(0),
              let unitID = UUID(uuidString: rawUnit) else {
            throw StoreError.productNotSellable
        }
        return SellableProduct(
            unitID: unitID,
            unitLabel: unit.columnText(1) ?? "",
            priceRupiah: unit.columnInt64(2),
            increment: Quantity(thousandths: unit.columnInt64(3))
        )
    }

    /// Quantity rules for this story: base unit only, positive, at least one
    /// increment and an exact multiple of it (Technical Requirements §3).
    private static func validatedQuantity(
        _ thousandths: Int64,
        increment: Quantity,
        unitLabel: String
    ) throws -> Quantity {
        let label = unitLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let step = increment.displayText
        guard thousandths > 0, thousandths >= increment.thousandths else {
            throw StoreError.invalidValue("Kuantitas minimal \(step) \(label).")
        }
        guard thousandths % increment.thousandths == 0 else {
            throw StoreError.invalidValue("Kuantitas harus kelipatan \(step) \(label).")
        }
        guard thousandths <= Quantity.maximumMagnitude else {
            throw StoreError.invalidValue("Kuantitas terlalu besar.")
        }
        return Quantity(thousandths: thousandths)
    }
}
