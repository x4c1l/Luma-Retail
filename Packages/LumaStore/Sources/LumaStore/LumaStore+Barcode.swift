import CSQLite
import Foundation
import LumaDomain

// Barcode lookup for the scan screen (SCN-01, CAT-02).
//
// One read on the existing connection. The code is matched as text, so leading
// zeros are preserved, and nothing is written: scanning never changes stock or
// the catalog.
extension LumaStore {
    public func matchBarcode(_ code: String) async throws -> BarcodeMatch {
        guard let normalized = try ProductValidator.normalizedBarcode(code) else {
            throw StoreError.invalidValue("Kode barcode kosong.")
        }

        let statement = try connection.prepare("""
            SELECT p.id, p.name, u.selling_price_rupiah,
                   COALESCE(b.quantity_thousandths, 0), u.label, u.id,
                   p.base_increment_thousandths, p.is_active, bc.text
            FROM barcode bc
            JOIN product p ON p.id = bc.product_id
            JOIN product_unit u ON u.product_id = p.id AND u.is_base = 1
            LEFT JOIN stock_balance b ON b.product_id = p.id
            WHERE bc.text = ?
            ORDER BY p.is_active DESC, p.name COLLATE NOCASE, p.id
            LIMIT 1
            """)
        try statement.bindText(normalized, at: 1)

        guard try statement.step(),
              let rawID = statement.columnText(0),
              let id = UUID(uuidString: rawID)
        else {
            return .unknown
        }

        let summary = ProductSummary(
            id: id,
            name: statement.columnText(1) ?? "",
            sellingPrice: Money(rupiah: statement.columnInt64(2)),
            balance: Quantity(thousandths: statement.columnInt64(3)),
            baseUnitID: try LumaStore.requireUUID(statement.columnText(5)),
            baseUnitLabel: statement.columnText(4) ?? "",
            baseIncrement: Quantity(thousandths: statement.columnInt64(6)),
            isActive: statement.columnInt64(7) == 1,
            barcode: statement.columnText(8)
        )
        return summary.isActive ? .active(summary) : .archived(summary)
    }
}
