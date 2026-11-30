import Foundation

/// Schema version 2: basic catalog and stock records (LR-2.1).
///
/// Money columns are whole rupiah integers. Quantities are signed 64-bit
/// thousandths of the base unit. Barcode text keeps leading zeros and is only
/// unique among active rows, so an archived product's code can be reused.
enum SchemaV2 {
    static let sql = """
    CREATE TABLE product (
        id TEXT PRIMARY KEY NOT NULL,
        shop_id TEXT NOT NULL REFERENCES shop (id),
        name TEXT NOT NULL CHECK (length(trim(name)) > 0),
        search_key TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        category TEXT,
        base_increment_thousandths INTEGER NOT NULL DEFAULT 1000
            CHECK (base_increment_thousandths > 0),
        last_cost_rupiah INTEGER
            CHECK (last_cost_rupiah IS NULL OR last_cost_rupiah >= 0),
        cost_source TEXT
            CHECK (cost_source IS NULL OR cost_source IN ('opening', 'receipt', 'manual')),
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        archived_at_ms INTEGER,
        CHECK (archived_at_ms IS NULL OR is_active = 0)
    );

    CREATE INDEX product_search_key ON product (search_key);
    CREATE INDEX product_active ON product (is_active);

    CREATE TABLE product_unit (
        id TEXT PRIMARY KEY NOT NULL,
        product_id TEXT NOT NULL REFERENCES product (id) ON DELETE CASCADE,
        label TEXT NOT NULL CHECK (length(trim(label)) > 0),
        factor_thousandths INTEGER NOT NULL CHECK (factor_thousandths > 0),
        is_base INTEGER NOT NULL DEFAULT 0 CHECK (is_base IN (0, 1)),
        selling_price_rupiah INTEGER
            CHECK (selling_price_rupiah IS NULL OR selling_price_rupiah >= 0),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        CHECK (is_base = 0 OR factor_thousandths = 1000),
        CHECK (is_base = 0 OR selling_price_rupiah IS NOT NULL)
    );

    CREATE UNIQUE INDEX product_unit_base_unique
        ON product_unit (product_id) WHERE is_base = 1;
    CREATE INDEX product_unit_product ON product_unit (product_id);

    CREATE TABLE barcode (
        id TEXT PRIMARY KEY NOT NULL,
        shop_id TEXT NOT NULL REFERENCES shop (id),
        product_id TEXT NOT NULL REFERENCES product (id) ON DELETE CASCADE,
        product_unit_id TEXT NOT NULL REFERENCES product_unit (id) ON DELETE CASCADE,
        text TEXT NOT NULL CHECK (length(text) > 0),
        is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
        format TEXT,
        created_at_ms INTEGER NOT NULL
    );

    CREATE UNIQUE INDEX barcode_active_unique
        ON barcode (shop_id, text) WHERE is_active = 1;
    CREATE INDEX barcode_product ON barcode (product_id);

    CREATE TABLE stock_movement (
        id TEXT PRIMARY KEY NOT NULL,
        product_id TEXT NOT NULL REFERENCES product (id) ON DELETE CASCADE,
        kind TEXT NOT NULL
            CHECK (kind IN ('opening', 'receipt', 'count', 'sale', 'void')),
        quantity_delta_thousandths INTEGER NOT NULL,
        balance_before_thousandths INTEGER NOT NULL,
        balance_after_thousandths INTEGER NOT NULL,
        event_at_ms INTEGER NOT NULL,
        unit_cost_rupiah INTEGER
            CHECK (unit_cost_rupiah IS NULL OR unit_cost_rupiah >= 0),
        supplier TEXT,
        reason TEXT,
        source_reference TEXT,
        CHECK (balance_after_thousandths =
               balance_before_thousandths + quantity_delta_thousandths)
    );

    CREATE INDEX stock_movement_product
        ON stock_movement (product_id, event_at_ms);

    CREATE TABLE stock_balance (
        product_id TEXT PRIMARY KEY NOT NULL REFERENCES product (id) ON DELETE CASCADE,
        quantity_thousandths INTEGER NOT NULL DEFAULT 0,
        updated_at_ms INTEGER NOT NULL
    );
    """
}
