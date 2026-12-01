import Foundation

/// Schema version 6: transaction discount, PPN and the payment guard (LR-3.1).
///
/// Totals stay whole rupiah. A sale stores the selection that was applied
/// (`discount_type`, `discount_value`), the computed rupiah discount, and the
/// PPN basis-point rate, taxable base and tax, so a receipt recomputes nothing
/// from current settings. Each line keeps its share of the discount. The cart
/// draft keeps the pending selection plus the PPN setting it was priced with,
/// which is how a mid-sale settings change becomes a review instead of a silent
/// new total.
///
/// Rows written before this version keep zero discount and no PPN. `tax_base`
/// is backfilled to the old subtotal, because that is what the old total was
/// built from; nothing else changes.
///
/// The two triggers make `payment.amount_rupiah = sale.total_rupiah` a schema
/// fact. A CHECK cannot reach another table, so the equivalent guard is a
/// trigger that aborts the write. Import paths and future writers hit the same
/// wall.
enum SchemaV6 {
    static let sql = """
    ALTER TABLE sale ADD COLUMN discount_type TEXT NOT NULL DEFAULT 'none'
        CHECK (discount_type IN ('none', 'amount', 'percent'));
    ALTER TABLE sale ADD COLUMN discount_value INTEGER NOT NULL DEFAULT 0
        CHECK (discount_value >= 0);
    ALTER TABLE sale ADD COLUMN discount_amount_rupiah INTEGER NOT NULL DEFAULT 0
        CHECK (discount_amount_rupiah >= 0 AND discount_amount_rupiah <= subtotal_rupiah);
    ALTER TABLE sale ADD COLUMN tax_rate_basis_points INTEGER NOT NULL DEFAULT 0
        CHECK (tax_rate_basis_points BETWEEN 0 AND 10000);
    ALTER TABLE sale ADD COLUMN tax_base_rupiah INTEGER NOT NULL DEFAULT 0
        CHECK (tax_base_rupiah >= 0);
    ALTER TABLE sale ADD COLUMN tax_amount_rupiah INTEGER NOT NULL DEFAULT 0
        CHECK (tax_amount_rupiah >= 0);

    UPDATE sale SET tax_base_rupiah = subtotal_rupiah - discount_amount_rupiah;

    ALTER TABLE sale_line ADD COLUMN allocated_discount_rupiah INTEGER NOT NULL DEFAULT 0
        CHECK (allocated_discount_rupiah >= 0
               AND allocated_discount_rupiah <= line_gross_rupiah);

    ALTER TABLE cart_draft ADD COLUMN discount_type TEXT NOT NULL DEFAULT 'none'
        CHECK (discount_type IN ('none', 'amount', 'percent'));
    ALTER TABLE cart_draft ADD COLUMN discount_value INTEGER NOT NULL DEFAULT 0
        CHECK (discount_value >= 0);
    ALTER TABLE cart_draft ADD COLUMN tax_enabled INTEGER NOT NULL DEFAULT 0
        CHECK (tax_enabled IN (0, 1));
    ALTER TABLE cart_draft ADD COLUMN tax_rate_basis_points INTEGER NOT NULL DEFAULT 0
        CHECK (tax_rate_basis_points BETWEEN 0 AND 10000);

    CREATE TRIGGER payment_amount_matches_sale_insert
    BEFORE INSERT ON payment
    FOR EACH ROW
    WHEN NEW.amount_rupiah <> (SELECT total_rupiah FROM sale WHERE id = NEW.sale_id)
    BEGIN
        SELECT RAISE(ABORT, 'payment amount must equal sale total');
    END;

    CREATE TRIGGER payment_amount_matches_sale_update
    BEFORE UPDATE OF amount_rupiah, sale_id ON payment
    FOR EACH ROW
    WHEN NEW.amount_rupiah <> (SELECT total_rupiah FROM sale WHERE id = NEW.sale_id)
    BEGIN
        SELECT RAISE(ABORT, 'payment amount must equal sale total');
    END;
    """
}
