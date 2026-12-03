import Foundation
import LumaDomain

// Checkout implementation of `SaleStore` on the single `LumaStore` writer.
//
// One `BEGIN IMMEDIATE` covers the sale, its line snapshots, the settlement,
// every stock movement and balance update, and the cart clear. A throw rolls
// all of it back, so a sale row can never exist without its stock effect or the
// other way around.
extension LumaStore {
    public func sale(id: UUID) async throws -> Sale? {
        try Self.readSale(id: id, connection: connection)
    }

    public func recentSales(limit: Int) async throws -> [SaleSummary] {
        let bounded = min(max(limit, 1), 200)
        let statement = try connection.prepare("""
            SELECT s.id, s.reference, s.occurred_at_ms, s.total_rupiah,
                   p.method, s.status
            FROM sale s
            JOIN payment p ON p.sale_id = s.id
            ORDER BY s.occurred_at_ms DESC, s.rowid DESC
            LIMIT ?
            """)
        try statement.bindInt64(Int64(bounded), at: 1)

        var rows: [(id: UUID, reference: String, occurredAt: Date, total: Money, method: PaymentMethod?, status: SaleStatus)] = []
        while try statement.step() {
            guard let rawID = statement.columnText(0),
                  let id = UUID(uuidString: rawID) else {
                continue
            }
            rows.append((
                id: id,
                reference: statement.columnText(1) ?? "",
                occurredAt: Date(epochMilliseconds: statement.columnInt64(2)),
                total: Money(rupiah: statement.columnInt64(3)),
                method: statement.columnText(4).flatMap(PaymentMethod.init(rawValue:)),
                status: SaleStatus(rawValue: statement.columnText(5) ?? "") ?? .paid
            ))
        }
        let itemSummaries = try Self.readSaleItemSummaries(saleIDs: rows.map(\.id), connection: connection)
        return rows.map { row in
            SaleSummary(
                id: row.id,
                reference: row.reference,
                occurredAt: row.occurredAt,
                total: row.total,
                method: row.method,
                status: row.status,
                itemSummary: itemSummaries[row.id]
            )
        }
    }

    internal static func readSaleItemSummaries(
        saleIDs: [UUID],
        connection: SQLiteConnection
    ) throws -> [UUID: String] {
        guard !saleIDs.isEmpty else { return [:] }
        var grouped: [UUID: [(name: String, quantity: Quantity, unit: String)]] = [:]
        // Batch in chunks well below SQLite's default 999 parameter limit.
        let chunkSize = 200
        var offset = 0
        while offset < saleIDs.count {
            let chunk = Array(saleIDs[offset..<min(offset + chunkSize, saleIDs.count)])
            offset += chunkSize
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
            let sql = """
                SELECT sale_id, product_name, quantity_thousandths, unit_label
                FROM sale_line
                WHERE sale_id IN (\(placeholders))
                ORDER BY position, id
                """
            let statement = try connection.prepare(sql)
            for (idx, id) in chunk.enumerated() {
                try statement.bindText(id.uuidString, at: Int32(idx + 1))
            }
            while try statement.step() {
                guard let rawSaleID = statement.columnText(0),
                      let saleID = UUID(uuidString: rawSaleID) else {
                    continue
                }
                let name = statement.columnText(1) ?? ""
                let qty = Quantity(thousandths: statement.columnInt64(2))
                let unit = statement.columnText(3) ?? ""
                grouped[saleID, default: []].append((name: name, quantity: qty, unit: unit))
            }
        }
        return grouped.compactMapValues { summarizeSaleItems($0) }
    }

    internal static func summarizeSaleItems(
        _ lines: [(name: String, quantity: Quantity, unit: String)]
    ) -> String? {
        guard !lines.isEmpty else { return nil }
        if lines.count == 1, let first = lines.first {
            let trimmedUnit = first.unit.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedUnit.isEmpty {
                return "\(first.name) (\(first.quantity.displayText)x)"
            }
            return "\(first.name) \(first.quantity.displayText) \(trimmedUnit)"
        }
        let previewNames = lines.prefix(2).map(\.name).joined(separator: ", ")
        if lines.count > 2 {
            return "\(previewNames), +\(lines.count - 2) lain"
        }
        return previewNames
    }

    public func checkout(_ request: CheckoutRequest) async throws -> Sale {
        try connection.withWriteTransaction {
            let shopID = try currentShopIdentifier()

            // Idempotency first: a repeated key returns the recorded sale even
            // after the cart was emptied or the app restarted.
            if let existing = try Self.readSale(
                checkoutID: request.checkoutID,
                shopID: shopID,
                connection: connection
            ) {
                return existing
            }

            let cart = try Self.readCart(connection)
            guard !cart.isEmpty else {
                throw StoreError.cartEmpty
            }
            // The cashier saw a total; a price or PPN change since then is
            // confirmed on D14, never applied under their hands (LR-3.1).
            guard !cart.review.needsReview else {
                throw StoreError.pricingReviewPending
            }

            let zeroDue = cart.total.isZero
            if zeroDue {
                guard request.method == nil else {
                    throw StoreError.invalidValue("Total nol tidak memakai metode pembayaran.")
                }
            } else {
                guard let method = request.method else {
                    throw StoreError.paymentMethodRequired
                }
                if method == .qris {
                    guard request.confirmedAt != nil else {
                        throw StoreError.manualConfirmationRequired
                    }
                }
            }

            let now = Date()
            let businessDate = Self.businessDate(
                for: now,
                timeZoneIdentifier: try shopTimeZoneIdentifier(shopID: shopID)
            )
            let shopSnapshot = try shopReceiptSnapshot(shopID: shopID)
            let reference = try nextSaleReference(
                shopID: shopID,
                businessDate: businessDate
            )
            let saleID = UUID()
            let confirmedAt = request.method == .qris ? request.confirmedAt : nil

            try insertSale(
                id: saleID,
                shopID: shopID,
                reference: reference,
                request: request,
                cart: cart,
                businessDate: businessDate,
                shopSnapshot: shopSnapshot,
                now: now
            )
            try insertSaleLines(saleID: saleID, cart: cart, now: now)
            _ = try insertPayment(
                saleID: saleID,
                method: request.method,
                amount: cart.total,
                occurredAt: now,
                confirmedAt: confirmedAt
            )
            try applySaleStock(
                cart: cart,
                saleReference: reference,
                occurredAt: now
            )
            try consumeCart(cart, now: now)

            guard let committed = try Self.readSale(id: saleID, connection: connection) else {
                throw StoreError.invalidValue("Penjualan tersimpan tetapi gagal dibaca.")
            }
            return committed
        }
    }

    // MARK: - SAL-06 full void

    /// Cancels one paid sale without touching its money.
    ///
    /// One `BEGIN IMMEDIATE` covers the status check, the void row, every
    /// reversed stock movement and the status flip, so a throw leaves the sale
    /// paid with no partial cancellation behind. Money columns and the payment
    /// row are never updated: the payment triggers from 3.1 would refuse a
    /// total rewrite anyway, and a void is a status change, not a repricing.
    public func voidSale(_ request: VoidSaleRequest) async throws -> Sale {
        try connection.withWriteTransaction {
            guard let sale = try Self.readSale(
                id: request.saleID,
                connection: connection
            ) else {
                throw StoreError.saleNotFound
            }

            // A retry of the same intent: hand back what is already recorded
            // instead of voiding a second time. A different key on an already
            // voided sale is a real second cancellation and is refused.
            if let recorded = sale.void {
                guard recorded.operationKey == request.operationKey else {
                    throw StoreError.saleAlreadyVoided
                }
                return sale
            }
            guard sale.status == .paid else {
                throw StoreError.saleAlreadyVoided
            }

            let reason = try ProductValidator.normalizedReason(request.reason)
            let now = Date()
            let voidedAt = request.voidedAt ?? now
            // The void has its own posting date. A sale from last night voided
            // this morning belongs to this morning, in the shop's time zone.
            let businessDate = Self.businessDate(
                for: voidedAt,
                timeZoneIdentifier: try shopTimeZoneIdentifier(
                    shopID: try shopIdentifier(forSaleID: sale.id)
                )
            )

            try insertVoid(
                saleID: sale.id,
                operationKey: request.operationKey,
                reason: reason,
                voidedAt: voidedAt,
                businessDate: businessDate
            )
            try reverseSaleStock(sale: sale, reason: reason, voidedAt: voidedAt, now: now)

            let mark = try connection.prepare(
                "UPDATE sale SET status = 'voided' WHERE id = ? AND status = 'paid'"
            )
            try mark.bindText(sale.id.uuidString, at: 1)
            try mark.run()
            guard mark.changes == 1 else {
                throw StoreError.saleAlreadyVoided
            }

            guard let committed = try Self.readSale(
                id: sale.id,
                connection: connection
            ) else {
                throw StoreError.invalidValue("Pembatalan tersimpan tetapi gagal dibaca.")
            }
            return committed
        }
    }

    private func insertVoid(
        saleID: UUID,
        operationKey: UUID,
        reason: String,
        voidedAt: Date,
        businessDate: String
    ) throws {
        let statement = try connection.prepare("""
            INSERT INTO sale_void (
                id, sale_id, operation_key, reason, voided_at_ms, business_date
            ) VALUES (?, ?, ?, ?, ?, ?)
            """)
        try statement.bindText(UUID().uuidString, at: 1)
        try statement.bindText(saleID.uuidString, at: 2)
        try statement.bindText(operationKey.uuidString, at: 3)
        try statement.bindText(reason, at: 4)
        try statement.bindInt64(voidedAt.epochMilliseconds, at: 5)
        try statement.bindText(businessDate, at: 6)
        try statement.run()
    }

    /// Posts one `void` movement per original sale movement.
    ///
    /// The quantity comes from the movement that was booked, never from the
    /// balance of today: another sale in between must not change how much comes
    /// back. `source_reference` points at the reversed movement, so the pair
    /// stays recognisable even when the same product appears on several sales.
    private func reverseSaleStock(
        sale: Sale,
        reason: String,
        voidedAt: Date,
        now: Date
    ) throws {
        let statement = try connection.prepare("""
            SELECT id, product_id, quantity_delta_thousandths
            FROM stock_movement
            WHERE kind = 'sale' AND source_reference = ?
            ORDER BY event_at_ms, rowid
            """)
        try statement.bindText(sale.reference, at: 1)

        var originals: [(id: UUID, productID: UUID, deltaThousandths: Int64)] = []
        while try statement.step() {
            guard let rawID = statement.columnText(0),
                  let movementID = UUID(uuidString: rawID),
                  let rawProduct = statement.columnText(1),
                  let productID = UUID(uuidString: rawProduct) else {
                continue
            }
            originals.append((movementID, productID, statement.columnInt64(2)))
        }

        for original in originals {
            _ = try StockWriter.apply(
                connection,
                productID: original.productID,
                kind: .void,
                deltaThousandths: -original.deltaThousandths,
                eventAt: voidedAt,
                writtenAt: now,
                unitCostRupiah: nil,
                supplier: nil,
                reason: reason,
                sourceReference: original.id.uuidString
            )
        }
    }

    // MARK: - Writes

    private func insertSale(
        id: UUID,
        shopID: UUID,
        reference: String,
        request: CheckoutRequest,
        cart: CartDraft,
        businessDate: String,
        shopSnapshot: (name: String, header: String, footer: String),
        now: Date
    ) throws {
        let statement = try connection.prepare("""
            INSERT INTO sale (
                id, shop_id, reference, checkout_uuid, occurred_at_ms,
                business_date, subtotal_rupiah, total_rupiah, status,
                shop_name, receipt_header, receipt_footer,
                discount_type, discount_value, discount_amount_rupiah,
                tax_rate_basis_points, tax_base_rupiah, tax_amount_rupiah
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'paid', ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """)
        try statement.bindText(id.uuidString, at: 1)
        try statement.bindText(shopID.uuidString, at: 2)
        try statement.bindText(reference, at: 3)
        try statement.bindText(request.checkoutID.uuidString, at: 4)
        try statement.bindInt64(now.epochMilliseconds, at: 5)
        try statement.bindText(businessDate, at: 6)
        try statement.bindInt64(cart.subtotal.rupiah, at: 7)
        try statement.bindInt64(cart.total.rupiah, at: 8)
        try statement.bindText(shopSnapshot.name, at: 9)
        try statement.bindText(shopSnapshot.header, at: 10)
        try statement.bindText(shopSnapshot.footer, at: 11)
        try statement.bindText(cart.discount.kind.rawValue, at: 12)
        try statement.bindInt64(cart.discount.storedValue, at: 13)
        try statement.bindInt64(cart.discountAmount.rupiah, at: 14)
        try statement.bindInt64(Int64(cart.taxRateBasisPoints), at: 15)
        try statement.bindInt64(cart.taxBase.rupiah, at: 16)
        try statement.bindInt64(cart.taxAmount.rupiah, at: 17)
        try statement.run()
    }

    private func insertSaleLines(saleID: UUID, cart: CartDraft, now: Date) throws {
        for (position, line) in cart.lines.enumerated() {
            let statement = try connection.prepare("""
                INSERT INTO sale_line (
                    id, sale_id, product_id, product_unit_id, product_name,
                    unit_label, quantity_thousandths, unit_factor_thousandths,
                    unit_price_rupiah, line_gross_rupiah,
                    allocated_discount_rupiah, unit_cost_rupiah, position,
                    created_at_ms
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            try statement.bindText(UUID().uuidString, at: 1)
            try statement.bindText(saleID.uuidString, at: 2)
            try statement.bindOptionalText(line.productID.uuidString, at: 3)
            try statement.bindOptionalText(line.productUnitID.uuidString, at: 4)
            try statement.bindText(line.productName, at: 5)
            try statement.bindText(line.unitLabel, at: 6)
            try statement.bindInt64(line.baseQuantity.thousandths, at: 7)
            try statement.bindInt64(line.factor.thousandths, at: 8)
            try statement.bindInt64(line.unitPrice.rupiah, at: 9)
            try statement.bindInt64(line.lineGross.rupiah, at: 10)
            try statement.bindInt64(line.allocatedDiscount.rupiah, at: 11)
            try statement.bindOptionalInt64(
                try lastCostRupiah(productID: line.productID).map(Int64.init),
                at: 12
            )
            try statement.bindInt64(Int64(position), at: 13)
            try statement.bindInt64(now.epochMilliseconds, at: 14)
            try statement.run()
        }
    }

    private func insertPayment(
        saleID: UUID,
        method: PaymentMethod?,
        amount: Money,
        occurredAt: Date,
        confirmedAt: Date?
    ) throws -> UUID {
        let paymentID = UUID()
        let statement = try connection.prepare("""
            INSERT INTO payment (
                id, sale_id, method, amount_rupiah, occurred_at_ms, confirmed_at_ms
            ) VALUES (?, ?, ?, ?, ?, ?)
            """)
        try statement.bindText(paymentID.uuidString, at: 1)
        try statement.bindText(saleID.uuidString, at: 2)
        try statement.bindOptionalText(method?.rawValue, at: 3)
        try statement.bindInt64(amount.rupiah, at: 4)
        try statement.bindInt64(occurredAt.epochMilliseconds, at: 5)
        try statement.bindOptionalInt64(confirmedAt?.epochMilliseconds, at: 6)
        try statement.run()
        return paymentID
    }

    /// One movement per line, posted through the single stock writer so the
    /// balance and the history always agree. The balance may go negative:
    /// selling above the recorded balance is allowed (STK-01).
    private func applySaleStock(
        cart: CartDraft,
        saleReference: String,
        occurredAt: Date
    ) throws {
        for line in cart.lines {
            _ = try StockWriter.apply(
                connection,
                productID: line.productID,
                kind: .sale,
                deltaThousandths: -line.baseQuantity.thousandths,
                eventAt: occurredAt,
                writtenAt: occurredAt,
                unitCostRupiah: try lastCostRupiah(productID: line.productID)
                    .map(Int64.init),
                supplier: nil,
                reason: nil,
                sourceReference: saleReference
            )
        }
    }

    private func consumeCart(_ cart: CartDraft, now: Date) throws {
        let delete = try connection.prepare("DELETE FROM cart_line WHERE cart_id = ?")
        try delete.bindText(cart.id.uuidString, at: 1)
        try delete.run()

        let touch = try connection.prepare(
            "UPDATE cart_draft SET updated_at_ms = ? WHERE id = ?"
        )
        try touch.bindInt64(now.epochMilliseconds, at: 1)
        try touch.bindText(cart.id.uuidString, at: 2)
        try touch.run()
        // The paid transaction takes its discount with it; the next cart starts
        // from today's PPN setting.
        try Self.resetPricing(cartID: cart.id, now: now, connection: connection)
    }

    // MARK: - Reference counter

    private func nextSaleReference(shopID: UUID, businessDate: String) throws -> String {
        let dateKey = businessDate.replacingOccurrences(of: "-", with: "")
        let read = try connection.prepare(
            "SELECT last_sequence FROM sale_counter WHERE shop_id = ? AND date_key = ?"
        )
        try read.bindText(shopID.uuidString, at: 1)
        try read.bindText(dateKey, at: 2)
        let previous = try read.step() ? read.columnInt64(0) : 0

        let (next, overflow) = previous.addingReportingOverflow(1)
        guard !overflow, next > 0 else {
            throw StoreError.invalidValue("Nomor penjualan sudah mencapai batas.")
        }

        let write = try connection.prepare("""
            INSERT INTO sale_counter (shop_id, date_key, last_sequence)
            VALUES (?, ?, ?)
            ON CONFLICT(shop_id, date_key) DO UPDATE SET
                last_sequence = excluded.last_sequence
            """)
        try write.bindText(shopID.uuidString, at: 1)
        try write.bindText(dateKey, at: 2)
        try write.bindInt64(next, at: 3)
        try write.run()

        return "LR-\(dateKey)-\(String(format: "%04lld", next))"
    }

    // MARK: - Reads

    private static func readSale(id: UUID, connection: SQLiteConnection) throws -> Sale? {
        let head = try connection.prepare("""
            SELECT s.id, s.reference, s.checkout_uuid, s.occurred_at_ms,
                   s.business_date, s.subtotal_rupiah, s.total_rupiah, s.status,
                   s.shop_name, s.receipt_header, s.receipt_footer,
                   p.id, p.method, p.amount_rupiah, p.occurred_at_ms, p.confirmed_at_ms,
                   s.discount_type, s.discount_value, s.discount_amount_rupiah,
                   s.tax_rate_basis_points, s.tax_base_rupiah, s.tax_amount_rupiah,
                   v.id, v.operation_key, v.reason, v.voided_at_ms, v.business_date
            FROM sale s
            JOIN payment p ON p.sale_id = s.id
            LEFT JOIN sale_void v ON v.sale_id = s.id
            WHERE s.id = ?
            """)
        try head.bindText(id.uuidString, at: 1)
        return try makeSale(from: head, connection: connection)
    }

    private static func readSale(
        checkoutID: UUID,
        shopID: UUID,
        connection: SQLiteConnection
    ) throws -> Sale? {
        let head = try connection.prepare(
            "SELECT id FROM sale WHERE shop_id = ? AND checkout_uuid = ?"
        )
        try head.bindText(shopID.uuidString, at: 1)
        try head.bindText(checkoutID.uuidString, at: 2)
        guard try head.step(), let raw = head.columnText(0), let id = UUID(uuidString: raw) else {
            return nil
        }
        return try readSale(id: id, connection: connection)
    }

    private static func makeSale(
        from head: SQLiteStatement,
        connection: SQLiteConnection
    ) throws -> Sale? {
        guard try head.step(),
              let rawSaleID = head.columnText(0),
              let saleID = UUID(uuidString: rawSaleID),
              let rawCheckout = head.columnText(2),
              let checkoutID = UUID(uuidString: rawCheckout),
              let rawPaymentID = head.columnText(11),
              let paymentID = UUID(uuidString: rawPaymentID)
        else {
            return nil
        }

        let method = head.columnText(12).flatMap(PaymentMethod.init(rawValue:))
        let confirmedAt: Date? = head.isNull(15)
            ? nil
            : Date(epochMilliseconds: head.columnInt64(15))

        let payment = Payment(
            id: paymentID,
            saleID: saleID,
            method: method,
            amount: Money(rupiah: head.columnInt64(13)),
            occurredAt: Date(epochMilliseconds: head.columnInt64(14)),
            confirmedAt: confirmedAt
        )

        // The void row, when the sale has one. The join is left, so a paid sale
        // simply carries `nil`.
        let voidRecord: SaleVoid?
        if let rawVoidID = head.columnText(22),
           let voidID = UUID(uuidString: rawVoidID),
           let operationKey = head.columnText(23).flatMap(UUID.init(uuidString:)) {
            voidRecord = SaleVoid(
                id: voidID,
                saleID: saleID,
                operationKey: operationKey,
                reason: head.columnText(24) ?? "",
                voidedAt: Date(epochMilliseconds: head.columnInt64(25)),
                businessDate: head.columnText(26) ?? ""
            )
        } else {
            voidRecord = nil
        }

        return Sale(
            id: saleID,
            reference: head.columnText(1) ?? "",
            checkoutID: checkoutID,
            occurredAt: Date(epochMilliseconds: head.columnInt64(3)),
            businessDate: head.columnText(4) ?? "",
            subtotal: Money(rupiah: head.columnInt64(5)),
            discount: try Self.storedDiscount(
                kind: head.columnText(16) ?? "none",
                value: head.columnInt64(17)
            ),
            discountAmount: Money(rupiah: head.columnInt64(18)),
            taxRateBasisPoints: Int(head.columnInt64(19)),
            taxBase: Money(rupiah: head.columnInt64(20)),
            taxAmount: Money(rupiah: head.columnInt64(21)),
            total: Money(rupiah: head.columnInt64(6)),
            status: SaleStatus(rawValue: head.columnText(7) ?? "") ?? .paid,
            shopName: head.columnText(8) ?? "",
            receiptHeader: head.columnText(9) ?? "",
            receiptFooter: head.columnText(10) ?? "",
            lines: try readSaleLines(saleID: saleID, connection: connection),
            payment: payment,
            void: voidRecord
        )
    }

    private static func readSaleLines(
        saleID: UUID,
        connection: SQLiteConnection
    ) throws -> [SaleLine] {
        let statement = try connection.prepare("""
            SELECT id, product_id, product_unit_id, product_name, unit_label,
                   quantity_thousandths, unit_price_rupiah, line_gross_rupiah,
                   unit_cost_rupiah, position, allocated_discount_rupiah,
                   unit_factor_thousandths
            FROM sale_line
            WHERE sale_id = ?
            ORDER BY position, id
            """)
        try statement.bindText(saleID.uuidString, at: 1)

        var lines: [SaleLine] = []
        while try statement.step() {
            guard let rawID = statement.columnText(0),
                  let id = UUID(uuidString: rawID) else {
                continue
            }
            let productID = statement.columnText(1).flatMap(UUID.init(uuidString:))
            let unitID = statement.columnText(2).flatMap(UUID.init(uuidString:))
            let cost = statement.isNull(8) ? nil : Money(rupiah: statement.columnInt64(8))
            lines.append(SaleLine(
                id: id,
                productID: productID,
                productUnitID: unitID,
                productName: statement.columnText(3) ?? "",
                unitLabel: statement.columnText(4) ?? "",
                quantity: Quantity(thousandths: statement.columnInt64(5)),
                unitFactor: Quantity(thousandths: statement.columnInt64(11)),
                unitPrice: Money(rupiah: statement.columnInt64(6)),
                lineGross: Money(rupiah: statement.columnInt64(7)),
                allocatedDiscount: Money(rupiah: statement.columnInt64(10)),
                unitCost: cost,
                position: Int(statement.columnInt64(9))
            ))
        }
        return lines
    }

    // MARK: - Helpers

    private func lastCostRupiah(productID: UUID) throws -> Int? {
        let statement = try connection.prepare(
            "SELECT last_cost_rupiah FROM product WHERE id = ?"
        )
        try statement.bindText(productID.uuidString, at: 1)
        guard try statement.step(), !statement.isNull(0) else {
            return nil
        }
        return Int(statement.columnInt64(0))
    }

    /// The shop that owns a sale, read from the sale row itself.
    private func shopIdentifier(forSaleID saleID: UUID) throws -> UUID {
        let statement = try connection.prepare("SELECT shop_id FROM sale WHERE id = ?")
        try statement.bindText(saleID.uuidString, at: 1)
        guard try statement.step(),
              let raw = statement.columnText(0),
              let id = UUID(uuidString: raw) else {
            throw StoreError.saleNotFound
        }
        return id
    }

    private func shopReceiptSnapshot(shopID: UUID) throws -> (name: String, header: String, footer: String) {
        let statement = try connection.prepare(
            "SELECT name, receipt_header, receipt_footer FROM shop WHERE id = ?"
        )
        try statement.bindText(shopID.uuidString, at: 1)
        guard try statement.step(), let name = statement.columnText(0) else {
            throw StoreError.shopNotConfigured
        }
        return (
            name: name,
            header: statement.columnText(1) ?? "",
            footer: statement.columnText(2) ?? ""
        )
    }

    func shopTimeZoneIdentifier(shopID: UUID) throws -> String {
        let statement = try connection.prepare("SELECT time_zone FROM shop WHERE id = ?")
        try statement.bindText(shopID.uuidString, at: 1)
        guard try statement.step(), let zone = statement.columnText(0) else {
            throw StoreError.shopNotConfigured
        }
        return zone
    }

    /// Store-local posting date, from the time zone persisted at setup.
    static func businessDate(
        for date: Date,
        timeZoneIdentifier: String
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
