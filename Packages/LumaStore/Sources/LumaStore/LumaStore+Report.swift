import Foundation
import LumaDomain

/// Read-only day aggregation for RPT-01 (story 4.1).
///
/// Beranda (D04) and Penjualan (D20) read the same two functions, so one
/// fixture cannot show two different totals. Nothing here writes, and no schema
/// changes are needed: the figures come from `sale`, `payment` and `sale_void`.
extension LumaStore {
    /// Everything recorded on `businessDate`, in the shop's own day boundaries.
    public func salesDay(_ businessDate: String) async throws -> SalesDay {
        guard businessDate.count == 10 else {
            throw StoreError.invalidValue("Tanggal ringkasan harus yyyy-MM-dd.")
        }

        // Sales are read as recorded, whatever happened to them later: a void
        // the next morning does not rewrite the paid day (PRD, void on a later
        // day). Net revenue is `subtotal - discount`, which is also the stored
        // tax base (SAL-03); the payment rows carry PPN.
        let recorded = try connection.prepare("""
            SELECT count(*),
                   COALESCE(SUM(s.subtotal_rupiah - s.discount_amount_rupiah), 0),
                   COALESCE(SUM(CASE WHEN p.method = 'cash' THEN p.amount_rupiah ELSE 0 END), 0),
                   COALESCE(SUM(CASE WHEN p.method = 'qris' THEN p.amount_rupiah ELSE 0 END), 0)
            FROM sale s
            JOIN payment p ON p.sale_id = s.id
            WHERE s.business_date = ?
            """)
        try recorded.bindText(businessDate, at: 1)

        var saleCount = 0
        var netSales = Money.zero
        var cashTotal = Money.zero
        var qrisTotal = Money.zero
        if try recorded.step() {
            saleCount = Int(recorded.columnInt64(0))
            netSales = Money(rupiah: recorded.columnInt64(1))
            cashTotal = Money(rupiah: recorded.columnInt64(2))
            qrisTotal = Money(rupiah: recorded.columnInt64(3))
        }

        // A void reverses the original sale's amounts on the day it was posted.
        let voids = try voidsPosted(on: businessDate)
        for voided in voids {
            netSales = netSales.subtracting(voided.netAmount)
            switch voided.method {
            case .cash:
                cashTotal = cashTotal.subtracting(voided.total)
            case .qris:
                qrisTotal = qrisTotal.subtracting(voided.total)
            case nil:
                // A zero-total sale has no payment method and no money to
                // reverse; only its revenue moves.
                break
            }
        }

        return SalesDay(
            businessDate: businessDate,
            netSales: netSales,
            cashTotal: cashTotal,
            qrisTotal: qrisTotal,
            saleCount: saleCount,
            voids: voids
        )
    }

    /// The same figures for today in the shop's time zone.
    ///
    /// The store owns the day boundary, so the screens never guess it and two
    /// tabs cannot disagree about which day they are showing.
    public func todaysSalesDay() async throws -> SalesDay {
        let shopID = try currentShopIdentifier()
        let timeZoneIdentifier = try shopTimeZoneIdentifier(shopID: shopID)
        let businessDate = Self.businessDate(
            for: Date(),
            timeZoneIdentifier: timeZoneIdentifier
        )
        return try await salesDay(businessDate)
    }

    /// The voids posted on `businessDate`, newest first, each with the sale it
    /// reversed so the original transaction stays traceable.
    private func voidsPosted(on businessDate: String) throws -> [VoidedSale] {
        let statement = try connection.prepare("""
            SELECT v.id, v.sale_id, s.reference, s.business_date, p.method,
                   s.subtotal_rupiah - s.discount_amount_rupiah, s.total_rupiah,
                   v.reason, v.voided_at_ms
            FROM sale_void v
            JOIN sale s ON s.id = v.sale_id
            JOIN payment p ON p.sale_id = s.id
            WHERE v.business_date = ?
            ORDER BY v.voided_at_ms DESC, v.rowid DESC
            """)
        try statement.bindText(businessDate, at: 1)

        var voids: [VoidedSale] = []
        while try statement.step() {
            guard let rawVoidID = statement.columnText(0),
                  let voidID = UUID(uuidString: rawVoidID),
                  let rawSaleID = statement.columnText(1),
                  let saleID = UUID(uuidString: rawSaleID) else {
                continue
            }
            voids.append(VoidedSale(
                id: voidID,
                saleID: saleID,
                reference: statement.columnText(2) ?? "",
                saleBusinessDate: statement.columnText(3) ?? "",
                method: statement.columnText(4).flatMap(PaymentMethod.init(rawValue:)),
                netAmount: Money(rupiah: statement.columnInt64(5)),
                total: Money(rupiah: statement.columnInt64(6)),
                reason: statement.columnText(7) ?? "",
                voidedAt: Date(epochMilliseconds: statement.columnInt64(8))
            ))
        }
        return voids
    }
}
