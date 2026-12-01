import Foundation

/// Schema version 8: the unit factor on each saved sale line (LR-3.2).
///
/// A cart line keeps its quantity in the selected unit. The sale line keeps the
/// base quantity, because that is what the stock movement booked, and the
/// factor that produced it, so a receipt can show `2 dus` for the same row
/// without guessing. Rows written before this version are base-unit rows and
/// default to 1000, which is exactly right for them.
enum SchemaV8 {
    static let sql = """
    ALTER TABLE sale_line ADD COLUMN unit_factor_thousandths INTEGER NOT NULL DEFAULT 1000
        CHECK (unit_factor_thousandths > 0);
    """
}
