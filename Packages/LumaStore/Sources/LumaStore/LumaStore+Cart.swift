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

    /// Adds one base increment of the product's base unit.
    ///
    /// The scan flow and the one-tap add always sell the base unit; D14 passes
    /// an explicit unit instead.
    public func addToCart(productID: UUID, quantityThousandths: Int64) async throws -> CartDraft {
        // The shop check comes first, exactly like the other cart writes, so an
        // unconfigured store reports that instead of a missing product.
        _ = try currentShopIdentifier()
        let baseUnitID = try Self.baseUnitIdentifier(
            productID: productID,
            connection: connection
        )
        return try await addToCart(
            productID: productID,
            unitID: baseUnitID,
            quantityThousandths: quantityThousandths
        )
    }

    public func addToCart(
        productID: UUID,
        unitID: UUID,
        quantityThousandths: Int64
    ) async throws -> CartDraft {
        try connection.withWriteTransaction {
            let shopID = try currentShopIdentifier()
            let target = try Self.sellableLineUnit(
                productID: productID,
                unitID: unitID,
                connection: connection
            )
            let quantity = try Self.validatedUnitQuantity(
                quantityThousandths,
                rule: target.rule,
                unitLabel: target.label
            )
            let now = Date()
            let cartID = try ensureCartDraft(shopID: shopID, now: now)
            if try Self.cartLineCount(cartID: cartID, connection: connection) == 0 {
                // A draft that survived an empty cart prices the new
                // transaction with today's setting, not the old one.
                try Self.resetPricing(cartID: cartID, now: now, connection: connection)
            }

            if let existing = try Self.findLine(
                cartID: cartID,
                productID: productID,
                unitID: unitID,
                connection: connection
            ) {
                let (sum, overflow) = existing.quantity.thousandths.addingReportingOverflow(
                    quantity.thousandths
                )
                guard !overflow else {
                    throw StoreError.invalidValue("Kuantitas terlalu besar.")
                }
                // The merged total must satisfy the same unit rule as one add.
                let merged = try Self.validatedUnitQuantity(
                    sum,
                    rule: target.rule,
                    unitLabel: target.label
                )
                let update = try connection.prepare(
                    "UPDATE cart_line SET quantity_thousandths = ?, updated_at_ms = ? WHERE id = ?"
                )
                try update.bindInt64(merged.thousandths, at: 1)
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
                try insert.bindText(unitID.uuidString, at: 4)
                try insert.bindInt64(quantity.thousandths, at: 5)
                try insert.bindInt64(target.priceRupiah, at: 6)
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
        let droppedDiscount = try connection.withWriteTransaction { () -> Bool in
            let context = try Self.lineContext(lineID, connection: connection)
            let quantity = try Self.validatedUnitQuantity(
                quantityThousandths,
                rule: context.rule,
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
            // A fixed discount above the new subtotal can no longer be paid.
            // Drop it in the same transaction, exactly like a removed line, so
            // the cart stays readable and checkout never fails on a dead
            // selection (LR-3.1 QA D1). The returned flag is what lets D14 say
            // so once instead of the discount vanishing without a word (S1).
            return try Self.sanitizeDiscount(
                cartID: context.cartID,
                now: now,
                connection: connection
            )
        }
        var cart = try Self.readCart(connection)
        cart.discountDropped = droppedDiscount
        return cart
    }

    public func setCartLineUnit(lineID: UUID, unitID: UUID) async throws -> CartDraft {
        let droppedDiscount = try connection.withWriteTransaction { () -> Bool in
            let context = try Self.lineContext(lineID, connection: connection)
            // The same unit is not a change: no conversion, no repricing, so a
            // standing discount cannot be lost either.
            guard context.unitID != unitID else { return false }
            let target = try Self.sellableLineUnit(
                productID: context.productID,
                unitID: unitID,
                connection: connection
            )
            let converted: Int64
            do {
                converted = try UnitMath.unitQuantity(
                    baseThousandths: context.baseQuantity.thousandths,
                    factorThousandths: target.factorThousandths
                )
            } catch {
                throw StoreError.invalidValue(
                    "Jumlah baris ini tidak bisa dinyatakan tepat dalam \(target.label). Hapus baris lalu tambahkan lagi dengan satuan itu."
                )
            }
            let quantity = try Self.validatedUnitQuantity(
                converted,
                rule: target.rule,
                unitLabel: target.label
            )
            let now = Date()
            let update = try connection.prepare("""
                UPDATE cart_line
                SET product_unit_id = ?, quantity_thousandths = ?,
                    unit_price_rupiah = ?, updated_at_ms = ?
                WHERE id = ?
                """)
            try update.bindText(unitID.uuidString, at: 1)
            try update.bindInt64(quantity.thousandths, at: 2)
            try update.bindInt64(target.priceRupiah, at: 3)
            try update.bindInt64(now.epochMilliseconds, at: 4)
            try update.bindText(lineID.uuidString, at: 5)
            try update.run()
            guard update.changes == 1 else {
                throw StoreError.cartLineNotFound
            }
            try touchCartDraft(context.cartID, now: now)
            // Switching unit rewrites the line price and quantity, so a nominal
            // discount can end up above the new subtotal. Drop it in the same
            // transaction and report it once through `discountDropped`, exactly
            // like a quantity change (LR-3.4, closing the LR-3.2 finding).
            return try Self.sanitizeDiscount(
                cartID: context.cartID,
                now: now,
                connection: connection
            )
        }
        var cart = try Self.readCart(connection)
        cart.discountDropped = droppedDiscount
        return cart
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
            let now = Date()
            try touchCartDraft(context.cartID, now: now)
            if try Self.cartLineCount(cartID: context.cartID, connection: connection) == 0 {
                try Self.resetPricing(cartID: context.cartID, now: now, connection: connection)
            } else {
                try Self.sanitizeDiscount(cartID: context.cartID, now: now, connection: connection)
            }
        }
        return try Self.readCart(connection)
    }

    /// Selects the transaction discount (D15) or clears it with `.none`.
    ///
    /// The selection is validated against the current subtotal before it is
    /// stored, so an impossible amount never reaches the total. Choosing a new
    /// type replaces the previous one; discounts never add up.
    public func setCartDiscount(_ discount: Discount) async throws -> CartDraft {
        try connection.withWriteTransaction {
            guard let cartID = try Self.currentCartIdentifier(connection) else {
                return
            }
            let cart = try Self.readCart(connection)
            guard !cart.isEmpty else {
                return
            }
            do {
                _ = try Pricing.discountAmount(discount, subtotal: cart.subtotal)
            } catch {
                throw Self.storeError(for: error)
            }
            try Self.writeDiscount(
                discount,
                cartID: cartID,
                now: Date(),
                connection: connection
            )
        }
        return try Self.readCart(connection)
    }

    /// The owner confirmed the recalculated cart after a price or PPN change.
    ///
    /// Every line takes the product's current price, the draft takes the
    /// current PPN setting, and a fixed discount that no longer fits is
    /// cleared rather than left impossible. The cart is never thrown away.
    public func confirmCartPricing() async throws -> CartDraft {
        try connection.withWriteTransaction {
            guard let cartID = try Self.currentCartIdentifier(connection) else {
                return
            }
            let now = Date()
            let lines = try connection.prepare("""
                SELECT cl.id, u.selling_price_rupiah
                FROM cart_line cl
                JOIN product p ON p.id = cl.product_id
                JOIN product_unit u ON u.id = cl.product_unit_id
                WHERE cl.cart_id = ?
                """)
            try lines.bindText(cartID.uuidString, at: 1)
            var refreshes: [(String, Int64)] = []
            while try lines.step() {
                if let rawLine = lines.columnText(0) {
                    refreshes.append((rawLine, lines.columnInt64(1)))
                }
            }
            for (rawLine, price) in refreshes {
                let update = try connection.prepare(
                    "UPDATE cart_line SET unit_price_rupiah = ?, updated_at_ms = ? WHERE id = ?"
                )
                try update.bindInt64(price, at: 1)
                try update.bindInt64(now.epochMilliseconds, at: 2)
                try update.bindText(rawLine, at: 3)
                try update.run()
            }

            let tax = try Self.shopTaxSnapshot(connection)
            let taxUpdate = try connection.prepare("""
                UPDATE cart_draft
                SET tax_enabled = ?, tax_rate_basis_points = ?, updated_at_ms = ?
                WHERE id = ?
                """)
            try taxUpdate.bindInt64(tax.isEnabled ? 1 : 0, at: 1)
            try taxUpdate.bindInt64(Int64(tax.rateBasisPoints), at: 2)
            try taxUpdate.bindInt64(now.epochMilliseconds, at: 3)
            try taxUpdate.bindText(cartID.uuidString, at: 4)
            try taxUpdate.run()

            // A fixed discount above the new subtotal cannot survive the
            // repricing; drop it instead of storing an impossible total.
            try Self.sanitizeDiscount(
                cartID: cartID,
                now: now,
                connection: connection
            )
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
                let now = Date()
                try touchCartDraft(cartID, now: now)
                try Self.resetPricing(cartID: cartID, now: now, connection: connection)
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
        let tax = try Self.shopTaxSnapshot(connection)
        let insert = try connection.prepare("""
            INSERT INTO cart_draft (
                id, shop_id, discount_type, discount_value,
                tax_enabled, tax_rate_basis_points, created_at_ms, updated_at_ms
            ) VALUES (?, ?, 'none', 0, ?, ?, ?, ?)
            """)
        try insert.bindText(id.uuidString, at: 1)
        try insert.bindText(shopID.uuidString, at: 2)
        try insert.bindInt64(tax.isEnabled ? 1 : 0, at: 3)
        try insert.bindInt64(Int64(tax.rateBasisPoints), at: 4)
        try insert.bindInt64(now.epochMilliseconds, at: 5)
        try insert.bindInt64(now.epochMilliseconds, at: 6)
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

    /// The draft with render-ready lines and priced totals, or an empty draft
    /// when no row exists.
    ///
    /// Totals come from `Pricing` in `LumaDomain`, using the draft's own
    /// discount selection and the PPN snapshot it was priced with. A price or
    /// shop-tax change since then is reported as a review instead of silently
    /// rewriting the total the cashier already saw.
    static func readCart(_ connection: SQLiteConnection) throws -> CartDraft {
        let head = try connection.prepare("""
            SELECT d.id, d.updated_at_ms, d.discount_type, d.discount_value,
                   d.tax_enabled, d.tax_rate_basis_points,
                   s.ppn_enabled, s.ppn_rate_basis_points
            FROM cart_draft d
            JOIN shop s ON s.id = d.shop_id
            """)
        guard try head.step(),
              let raw = head.columnText(0),
              let cartID = UUID(uuidString: raw) else {
            return emptyDraft()
        }

        let discount = try storedDiscount(
            kind: head.columnText(2) ?? "none",
            value: head.columnInt64(3)
        )
        let taxSnapshot = TaxSnapshot(
            isEnabled: head.columnInt64(4) == 1,
            rateBasisPoints: Int(head.columnInt64(5))
        )
        let shopTax = TaxSnapshot(
            isEnabled: head.columnInt64(6) == 1,
            rateBasisPoints: Int(head.columnInt64(7))
        )

        let rows = try withAvailableUnits(
            try readLines(cartID: cartID, connection: connection),
            connection: connection
        )
        let priced = try price(
            rows: rows,
            discount: discount,
            taxSnapshot: taxSnapshot
        )

        let lines = priced.lines
        let review = CartReview(
            repricedLineNames: rows.filter(\.priceChanged).map(\.line.productName),
            taxChanged: taxSnapshot != shopTax
        )
        // A closed-over write is impossible here: `readCart` only reads.
        return CartDraft(
            id: cartID,
            updatedAt: Date(epochMilliseconds: head.columnInt64(1)),
            lines: lines,
            subtotal: priced.subtotal,
            discount: discount,
            discountAmount: priced.discount,
            taxRateBasisPoints: taxSnapshot.isEnabled ? taxSnapshot.rateBasisPoints : 0,
            taxBase: priced.taxBase,
            taxAmount: priced.tax,
            total: priced.total,
            review: review
        )
    }

    static func emptyDraft() -> CartDraft {
        CartDraft(
            id: UUID(),
            updatedAt: Date(),
            lines: [],
            subtotal: .zero,
            total: .zero
        )
    }

    /// One cart line plus the catalog facts the pricing review needs.
    struct CartLineRow {
        var line: CartLine
        /// The product's current catalog price; differs from the snapshot when
        /// the product was repriced after the line was added.
        var catalogPrice: Money

        var priceChanged: Bool {
            catalogPrice != line.unitPrice
        }
    }

    /// Result of pricing the lines: the lines carry their gross and their
    /// discount share, and the totals match `Pricing.price`.
    struct PricedLines {
        var lines: [CartLine]
        var subtotal: Money
        var discount: Money
        var taxBase: Money
        var tax: Money
        var total: Money
    }

    private static func readLines(
        cartID: UUID,
        connection: SQLiteConnection
    ) throws -> [CartLineRow] {
        let statement = try connection.prepare("""
            SELECT cl.id, cl.product_id, cl.product_unit_id,
                   cl.quantity_thousandths, cl.unit_price_rupiah, cl.position,
                   p.name, p.is_active, u.label, p.base_increment_thousandths,
                   COALESCE(sb.quantity_thousandths, 0), u.selling_price_rupiah,
                   u.factor_thousandths, u.is_base
            FROM cart_line cl
            JOIN product p ON p.id = cl.product_id
            JOIN product_unit u ON u.id = cl.product_unit_id
            LEFT JOIN stock_balance sb ON sb.product_id = cl.product_id
            WHERE cl.cart_id = ?
            ORDER BY cl.position, cl.id
            """)
        try statement.bindText(cartID.uuidString, at: 1)

        var rows: [CartLineRow] = []
        while try statement.step() {
            guard let rawLineID = statement.columnText(0),
                  let lineID = UUID(uuidString: rawLineID),
                  let rawProductID = statement.columnText(1),
                  let productID = UUID(uuidString: rawProductID),
                  let rawUnitID = statement.columnText(2),
                  let unitID = UUID(uuidString: rawUnitID) else {
                continue
            }
            let unitPrice = Money(rupiah: statement.columnInt64(4))
            let quantity = Quantity(thousandths: statement.columnInt64(3))
            let factor = Quantity(thousandths: statement.columnInt64(12))
            let isBase = statement.columnInt64(13) == 1
            let base: Quantity
            do {
                base = Quantity(
                    thousandths: try UnitMath.baseQuantity(
                        quantityThousandths: quantity.thousandths,
                        factorThousandths: factor.thousandths
                    )
                )
            } catch {
                // Stored lines are always exact; a broken row must not price.
                throw StoreError.invalidValue("Baris keranjang tidak bisa dibaca.")
            }
            let line = CartLine(
                id: lineID,
                productID: productID,
                productUnitID: unitID,
                productName: statement.columnText(6) ?? "",
                unitLabel: statement.columnText(8) ?? "",
                unitPrice: unitPrice,
                quantity: quantity,
                factor: factor,
                baseQuantity: base,
                // One whole alternative unit is the smallest step; the base unit
                // follows the product's own increment, so 0,5 kg stays legal.
                increment: Quantity(
                    thousandths: isBase ? statement.columnInt64(9) : UnitMath.thousandthsPerUnit
                ),
                lineGross: try lineGross(unitPrice: unitPrice, quantity: quantity),
                balance: Quantity(thousandths: statement.columnInt64(10)),
                isProductArchived: statement.columnInt64(7) == 0,
                position: Int(statement.columnInt64(5))
            )
            rows.append(CartLineRow(
                line: line,
                catalogPrice: Money(rupiah: statement.columnInt64(11))
            ))
        }
        return rows
    }

    /// Prices the lines from the draft's stored selection and tax snapshot.
    private static func price(
        rows: [CartLineRow],
        discount: Discount,
        taxSnapshot: TaxSnapshot
    ) throws -> PricedLines {
        let gross = rows.map { $0.line.lineGross }
        let priced: PricedCart
        do {
            priced = try Pricing.price(
                lineGross: gross,
                discount: discount,
                taxRateBasisPoints: taxSnapshot.isEnabled ? taxSnapshot.rateBasisPoints : 0
            )
        } catch {
            throw storeError(for: error)
        }
        let lines = zip(rows, priced.allocatedDiscount).map { row, allocated in
            var copy = row.line
            copy.allocatedDiscount = allocated
            return copy
        }
        return PricedLines(
            lines: lines,
            subtotal: priced.subtotal,
            discount: priced.discount,
            taxBase: priced.taxBase,
            tax: priced.tax,
            total: priced.total
        )
    }

    private static func lineGross(unitPrice: Money, quantity: Quantity) throws -> Money {
        do {
            return try CartMath.lineGross(
                unitPriceRupiah: unitPrice.rupiah,
                quantityThousandths: quantity.thousandths
            )
        } catch {
            throw StoreError.invalidValue("Total keranjang melebihi batas.")
        }
    }

    /// The shop PPN setting, as the cart snapshot compares against.
    struct TaxSnapshot: Equatable {
        var isEnabled: Bool
        var rateBasisPoints: Int
    }

    static func storedDiscount(kind: String, value: Int64) throws -> Discount {
        do {
            return try Discount.stored(kind: kind, value: value)
        } catch {
            throw storeError(for: error)
        }
    }

    static func storeError(for error: Error) -> StoreError {
        switch error {
        case PricingError.negativeDiscount, PricingError.discountAboveSubtotal:
            return .invalidValue("Diskon tidak boleh melebihi subtotal.")
        case PricingError.percentOutOfRange, PricingError.rateOutOfRange:
            return .invalidValue("Diskon persen harus antara 0 dan 100.")
        case PricingError.negativeTaxBase, PricingError.invalidSelection:
            return .invalidValue("Setelan diskon tidak dikenal.")
        default:
            return .invalidValue("Total melebihi batas angka.")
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

    /// One line plus the unit facts a quantity edit or a unit switch needs.
    private struct LineContext {
        var cartID: UUID
        var productID: UUID
        var unitID: UUID
        var unitLabel: String
        var rule: UnitMath.Rule
        /// Base quantity the line currently books.
        var baseQuantity: Quantity
    }

    private static func lineContext(
        _ lineID: UUID,
        connection: SQLiteConnection
    ) throws -> LineContext {
        let statement = try connection.prepare("""
            SELECT cl.cart_id, cl.product_id, cl.product_unit_id,
                   p.base_increment_thousandths, u.label,
                   u.factor_thousandths, u.is_base, cl.quantity_thousandths
            FROM cart_line cl
            JOIN product p ON p.id = cl.product_id
            JOIN product_unit u ON u.id = cl.product_unit_id
            WHERE cl.id = ?
            """)
        try statement.bindText(lineID.uuidString, at: 1)
        guard try statement.step(),
              let cartID = UUID(uuidString: statement.columnText(0) ?? ""),
              let productID = UUID(uuidString: statement.columnText(1) ?? ""),
              let unitID = UUID(uuidString: statement.columnText(2) ?? "") else {
            throw StoreError.cartLineNotFound
        }
        let factor = statement.columnInt64(5)
        let base: Int64
        do {
            base = try UnitMath.baseQuantity(
                quantityThousandths: statement.columnInt64(7),
                factorThousandths: factor
            )
        } catch {
            throw StoreError.invalidValue("Baris keranjang tidak bisa dibaca.")
        }
        return LineContext(
            cartID: cartID,
            productID: productID,
            unitID: unitID,
            unitLabel: statement.columnText(4) ?? "",
            rule: UnitMath.Rule(
                factorThousandths: factor,
                isBase: statement.columnInt64(6) == 1,
                baseIncrementThousandths: statement.columnInt64(3)
            ),
            baseQuantity: Quantity(thousandths: base)
        )
    }

    // MARK: - Product lookup and validation

    /// One unit a line can be added in, with the rules that apply to it.
    private struct SellableLineUnit {
        var unitID: UUID
        var label: String
        var priceRupiah: Int64
        var factorThousandths: Int64
        var rule: UnitMath.Rule
    }

    private static func sellableLineUnit(
        productID: UUID,
        unitID: UUID,
        connection: SQLiteConnection
    ) throws -> SellableLineUnit {
        guard let unit = try readUnit(id: unitID, connection: connection),
              unit.productID == productID else {
            throw StoreError.unitNotFound
        }
        guard unit.isActive else {
            throw StoreError.unitNotSellable(unit.label)
        }
        guard let price = unit.sellingPrice else {
            throw StoreError.unitNotSellable(unit.label)
        }
        let increment = try baseIncrement(productID: productID, connection: connection)
        return SellableLineUnit(
            unitID: unit.id,
            label: unit.label,
            priceRupiah: price.rupiah,
            factorThousandths: unit.factor.thousandths,
            rule: UnitMath.Rule(
                factorThousandths: unit.factor.thousandths,
                isBase: unit.isBase,
                baseIncrementThousandths: increment
            )
        )
    }

    /// The product's base step, and the check that the product is sellable at
    /// all: an archived product is not.
    private static func baseIncrement(
        productID: UUID,
        connection: SQLiteConnection
    ) throws -> Int64 {
        let statement = try connection.prepare(
            "SELECT is_active, base_increment_thousandths FROM product WHERE id = ?"
        )
        try statement.bindText(productID.uuidString, at: 1)
        guard try statement.step() else {
            throw StoreError.productNotFound
        }
        guard statement.columnInt64(0) == 1 else {
            throw StoreError.productNotSellable
        }
        return statement.columnInt64(1)
    }

    // MARK: - Pricing state

    /// The single draft id, or `nil` before the first line was ever added.
    static func currentCartIdentifier(_ connection: SQLiteConnection) throws -> UUID? {
        let statement = try connection.prepare("SELECT id FROM cart_draft LIMIT 1")
        guard try statement.step(), let raw = statement.columnText(0) else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    static func cartLineCount(cartID: UUID, connection: SQLiteConnection) throws -> Int64 {
        let statement = try connection.prepare(
            "SELECT count(*) FROM cart_line WHERE cart_id = ?"
        )
        try statement.bindText(cartID.uuidString, at: 1)
        guard try statement.step() else { return 0 }
        return statement.columnInt64(0)
    }

    /// The shop PPN setting as it stands now. The draft stores a copy so a
    /// mid-cart change becomes a review step instead of a silent new total.
    static func shopTaxSnapshot(_ connection: SQLiteConnection) throws -> TaxSnapshot {
        let statement = try connection.prepare(
            "SELECT ppn_enabled, ppn_rate_basis_points FROM shop LIMIT 1"
        )
        guard try statement.step() else {
            return TaxSnapshot(isEnabled: false, rateBasisPoints: 0)
        }
        return TaxSnapshot(
            isEnabled: statement.columnInt64(0) == 1,
            rateBasisPoints: Int(statement.columnInt64(1))
        )
    }

    static func readStoredDiscount(
        cartID: UUID,
        connection: SQLiteConnection
    ) throws -> Discount {
        let statement = try connection.prepare(
            "SELECT discount_type, discount_value FROM cart_draft WHERE id = ?"
        )
        try statement.bindText(cartID.uuidString, at: 1)
        guard try statement.step() else { return .none }
        return try storedDiscount(
            kind: statement.columnText(0) ?? "none",
            value: statement.columnInt64(1)
        )
    }

    /// Persists a validated selection. One type at a time: the write replaces
    /// both columns, so an amount never survives next to a percentage.
    static func writeDiscount(
        _ discount: Discount,
        cartID: UUID,
        now: Date,
        connection: SQLiteConnection
    ) throws {
        let update = try connection.prepare("""
            UPDATE cart_draft
            SET discount_type = ?, discount_value = ?, updated_at_ms = ?
            WHERE id = ?
            """)
        try update.bindText(discount.kind.rawValue, at: 1)
        try update.bindInt64(discount.storedValue, at: 2)
        try update.bindInt64(now.epochMilliseconds, at: 3)
        try update.bindText(cartID.uuidString, at: 4)
        try update.run()
    }

    /// Drops a fixed discount that no longer fits the current subtotal.
    ///
    /// A percentage always fits by construction, so this touches nothing else.
    /// Drops a nominal discount that no longer fits the subtotal.
    ///
    /// Returns `true` only when a `.amount` selection was actually cleared, so
    /// the caller can tell the owner instead of losing the discount silently
    /// (LR-3.1 QA S1). A percentage discount is never dropped here: it is
    /// always in range, so it returns `false` without writing.
    @discardableResult
    static func sanitizeDiscount(
        cartID: UUID,
        now: Date,
        connection: SQLiteConnection
    ) throws -> Bool {
        let rows = try readLines(cartID: cartID, connection: connection)
        let subtotal = try Pricing.sum(rows.map { $0.line.lineGross })
        let selection = try readStoredDiscount(cartID: cartID, connection: connection)
        guard case .amount(let money) = selection, money.rupiah > subtotal.rupiah else {
            return false
        }
        try writeDiscount(.none, cartID: cartID, now: now, connection: connection)
        return true
    }

    /// Empty cart: no discount, and the PPN snapshot follows today's setting
    /// so the next transaction starts clean.
    static func resetPricing(
        cartID: UUID,
        now: Date,
        connection: SQLiteConnection
    ) throws {
        let tax = try shopTaxSnapshot(connection)
        let update = try connection.prepare("""
            UPDATE cart_draft
            SET discount_type = 'none', discount_value = 0,
                tax_enabled = ?, tax_rate_basis_points = ?, updated_at_ms = ?
            WHERE id = ?
            """)
        try update.bindInt64(tax.isEnabled ? 1 : 0, at: 1)
        try update.bindInt64(Int64(tax.rateBasisPoints), at: 2)
        try update.bindInt64(now.epochMilliseconds, at: 3)
        try update.bindText(cartID.uuidString, at: 4)
        try update.run()
    }

    /// Unit quantity rules (Technical Requirements §3, CAT-03).
    ///
    /// The base unit accepts its own increment steps, so 0,5 kg is a legal line
    /// on a product measured in kg. An alternative unit accepts whole units
    /// only: a receipt and a stock count can express `1 dus`, never `0,5 dus`.
    /// Either way the base quantity must stay an exact multiple of the base
    /// increment and inside the accepted magnitude, and nothing is clamped.
    private static func validatedUnitQuantity(
        _ thousandths: Int64,
        rule: UnitMath.Rule,
        unitLabel: String
    ) throws -> Quantity {
        let base: Int64
        do {
            base = try UnitMath.validatedQuantity(thousandths, rule: rule)
        } catch let error as UnitError {
            throw storeError(for: error, rule: rule, unitLabel: unitLabel)
        }
        guard base <= Quantity.maximumMagnitude else {
            throw StoreError.invalidValue("Kuantitas terlalu besar.")
        }
        return Quantity(thousandths: thousandths)
    }

    /// Indonesian message for each unit rule failure.
    static func storeError(
        for error: UnitError,
        rule: UnitMath.Rule,
        unitLabel: String,
        verb: String = "dijual"
    ) -> StoreError {
        let step = rule.isBase
            ? Quantity(thousandths: rule.baseIncrementThousandths).displayText
            : "1"
        switch error {
        case .nonPositiveQuantity:
            return .invalidValue("Kuantitas minimal \(step) \(unitLabel).")
        case .incrementMismatch:
            return .invalidValue("Kuantitas harus kelipatan \(step) \(unitLabel).")
        case .quantityNotWholeUnit:
            return .invalidValue("Satuan \(unitLabel) hanya bisa \(verb) dalam jumlah bulat.")
        case .nonRepresentableConversion:
            return .invalidValue("Kuantitas tidak bisa dinyatakan tepat di satuan itu.")
        case .invalidFactor:
            return .invalidValue("Faktor satuan harus lebih dari nol.")
        case .overflow:
            return .invalidValue("Kuantitas terlalu besar.")
        }
    }

    /// The sellable units of each product in the cart, so D14 can show a picker
    /// on the rows that have a choice. One unit means no picker.
    private static func withAvailableUnits(
        _ rows: [CartLineRow],
        connection: SQLiteConnection
    ) throws -> [CartLineRow] {
        var cache: [UUID: [ProductUnit]] = [:]
        return try rows.map { row in
            let productID = row.line.productID
            let units: [ProductUnit]
            if let cached = cache[productID] {
                units = cached
            } else {
                units = try readUnits(productID: productID, connection: connection)
                    .filter(\.isSellable)
                cache[productID] = units
            }
            var copy = row
            copy.line.availableUnits = units.count > 1 ? units : []
            return copy
        }
    }
}
