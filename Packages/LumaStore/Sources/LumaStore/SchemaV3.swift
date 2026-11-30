import Foundation

/// Schema version 3: the single local cart draft and its lines (LR-2.2).
///
/// One draft row per shop, enforced by the schema. Each line snapshots the unit
/// price at the moment it was added, so a later product price change never
/// changes an open cart. Quantities stay integer thousandths and money stays
/// whole rupiah. The cart reserves no stock.
enum SchemaV3 {
    static let sql = """
    CREATE TABLE cart_draft (
        id TEXT PRIMARY KEY NOT NULL,
        shop_id TEXT NOT NULL REFERENCES shop (id),
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
    );

    CREATE UNIQUE INDEX cart_draft_one_per_shop ON cart_draft (shop_id);

    CREATE TABLE cart_line (
        id TEXT PRIMARY KEY NOT NULL,
        cart_id TEXT NOT NULL REFERENCES cart_draft (id) ON DELETE CASCADE,
        product_id TEXT NOT NULL REFERENCES product (id),
        product_unit_id TEXT NOT NULL REFERENCES product_unit (id),
        quantity_thousandths INTEGER NOT NULL CHECK (quantity_thousandths > 0),
        unit_price_rupiah INTEGER NOT NULL CHECK (unit_price_rupiah >= 0),
        position INTEGER NOT NULL CHECK (position >= 0),
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
    );

    CREATE UNIQUE INDEX cart_line_product_unit_unique
        ON cart_line (cart_id, product_id, product_unit_id);
    CREATE INDEX cart_line_position ON cart_line (cart_id, position, id);
    CREATE INDEX cart_line_product ON cart_line (product_id);
    """
}
