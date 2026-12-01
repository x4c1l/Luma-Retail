import Foundation

/// Schema version 9: the record of a full void (SAL-06).
///
/// `sale.status` has carried the value `voided` since version 4, so nothing is
/// added to `sale`: the void only flips the status and leaves the money, the
/// lines and the payment row exactly as they were. This table is the audit
/// note: one row per sale, one row per operation key.
///
/// Both uniques are schema facts, not conventions:
/// `sale_void_sale_unique` makes a second void of the same sale impossible, and
/// `sale_void_operation_unique` makes a retried request collide instead of
/// writing a second cancellation. `business_date` is the posting date of the
/// void in the shop's time zone, kept apart from `sale.business_date`.
enum SchemaV9 {
    static let sql = """
    CREATE TABLE sale_void (
        id TEXT PRIMARY KEY NOT NULL,
        sale_id TEXT NOT NULL REFERENCES sale (id) ON DELETE CASCADE,
        operation_key TEXT NOT NULL CHECK (length(operation_key) > 0),
        reason TEXT NOT NULL CHECK (length(trim(reason)) > 0),
        voided_at_ms INTEGER NOT NULL,
        business_date TEXT NOT NULL CHECK (length(business_date) = 10)
    );

    CREATE UNIQUE INDEX sale_void_sale_unique ON sale_void (sale_id);
    CREATE UNIQUE INDEX sale_void_operation_unique ON sale_void (operation_key);
    """
}
