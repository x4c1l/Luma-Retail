import Foundation

/// Schema version 4: paid sales, settlements and the reference counter (LR-2.3).
///
/// Money is whole rupiah and quantities are thousandths. A sale keeps its own
/// reference and checkout UUID; the unique indexes make a repeated checkout
/// return the recorded sale instead of writing a second one. Lines keep a
/// snapshot of the name, unit, price and gross, so history stays readable after
/// the product changes or is removed. The cart is never a foreign key here.
enum SchemaV4 {
    static let sql = """
    CREATE TABLE sale (
        id TEXT PRIMARY KEY NOT NULL,
        shop_id TEXT NOT NULL REFERENCES shop (id),
        reference TEXT NOT NULL CHECK (length(reference) > 0),
        checkout_uuid TEXT NOT NULL CHECK (length(checkout_uuid) > 0),
        occurred_at_ms INTEGER NOT NULL,
        business_date TEXT NOT NULL CHECK (length(business_date) = 10),
        subtotal_rupiah INTEGER NOT NULL CHECK (subtotal_rupiah >= 0),
        total_rupiah INTEGER NOT NULL CHECK (total_rupiah >= 0),
        status TEXT NOT NULL DEFAULT 'paid' CHECK (status IN ('paid', 'voided'))
    );

    CREATE UNIQUE INDEX sale_reference_unique ON sale (shop_id, reference);
    CREATE UNIQUE INDEX sale_checkout_unique ON sale (shop_id, checkout_uuid);
    CREATE INDEX sale_occurred ON sale (occurred_at_ms);

    CREATE TABLE sale_line (
        id TEXT PRIMARY KEY NOT NULL,
        sale_id TEXT NOT NULL REFERENCES sale (id) ON DELETE CASCADE,
        product_id TEXT REFERENCES product (id) ON DELETE SET NULL,
        product_unit_id TEXT REFERENCES product_unit (id) ON DELETE SET NULL,
        product_name TEXT NOT NULL CHECK (length(trim(product_name)) > 0),
        unit_label TEXT NOT NULL CHECK (length(trim(unit_label)) > 0),
        quantity_thousandths INTEGER NOT NULL CHECK (quantity_thousandths > 0),
        unit_price_rupiah INTEGER NOT NULL CHECK (unit_price_rupiah >= 0),
        line_gross_rupiah INTEGER NOT NULL CHECK (line_gross_rupiah >= 0),
        unit_cost_rupiah INTEGER
            CHECK (unit_cost_rupiah IS NULL OR unit_cost_rupiah >= 0),
        position INTEGER NOT NULL CHECK (position >= 0),
        created_at_ms INTEGER NOT NULL
    );

    CREATE UNIQUE INDEX sale_line_position_unique ON sale_line (sale_id, position);
    CREATE INDEX sale_line_product ON sale_line (product_id);

    CREATE TABLE payment (
        id TEXT PRIMARY KEY NOT NULL,
        sale_id TEXT NOT NULL UNIQUE REFERENCES sale (id) ON DELETE CASCADE,
        method TEXT CHECK (method IS NULL OR method IN ('cash', 'qris')),
        amount_rupiah INTEGER NOT NULL CHECK (amount_rupiah >= 0),
        occurred_at_ms INTEGER NOT NULL,
        confirmed_at_ms INTEGER,
        CHECK (method IS NOT NULL OR amount_rupiah = 0),
        CHECK (method <> 'qris' OR confirmed_at_ms IS NOT NULL)
    );

    CREATE TABLE sale_counter (
        shop_id TEXT NOT NULL REFERENCES shop (id),
        date_key TEXT NOT NULL CHECK (length(date_key) = 8),
        last_sequence INTEGER NOT NULL CHECK (last_sequence >= 0),
        PRIMARY KEY (shop_id, date_key)
    );
    """
}
