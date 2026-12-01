import Foundation

/// Schema version 5: the receipt snapshot on each sale (LR-2.4).
///
/// A receipt is rendered only from stored rows. The shop name is captured at
/// checkout, so renaming the shop later never rewrites an old receipt. The
/// receipt header and footer stay empty until the editable template arrives in
/// 4.4; the columns exist now so that story changes no schema. Sales written
/// before this version take the current shop name once, during the migration.
enum SchemaV5 {
    static let sql = """
    ALTER TABLE sale ADD COLUMN shop_name TEXT NOT NULL DEFAULT '';
    ALTER TABLE sale ADD COLUMN receipt_header TEXT NOT NULL DEFAULT '';
    ALTER TABLE sale ADD COLUMN receipt_footer TEXT NOT NULL DEFAULT '';

    UPDATE sale
    SET shop_name = COALESCE((SELECT name FROM shop ORDER BY singleton LIMIT 1), '')
    WHERE shop_name = '';
    """
}
