import Foundation

/// Schema version 7: the other half of the payment guard (LR-3.1 QA F2).
///
/// Version 6 guarded `payment.amount_rupiah` against the sale total but not the
/// reverse: a direct `UPDATE sale SET total_rupiah` could leave a sale whose
/// total disagrees with the amount the owner took. This trigger closes that
/// path, so `sale.total_rupiah = payment.amount_rupiah` holds whichever side is
/// written.
///
/// A sale is inserted before its payment row, so no insert-side trigger is
/// needed; the payment insert trigger from v6 already compares the two.
enum SchemaV7 {
    static let sql = """
    CREATE TRIGGER sale_total_matches_payment_update
    BEFORE UPDATE OF total_rupiah ON sale
    FOR EACH ROW
    WHEN EXISTS (
        SELECT 1 FROM payment
        WHERE sale_id = NEW.id AND amount_rupiah <> NEW.total_rupiah
    )
    BEGIN
        SELECT RAISE(ABORT, 'sale total must equal payment amount');
    END;
    """
}
