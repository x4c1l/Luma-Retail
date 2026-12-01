# LumaStore

Local SQLite persistence for Luma Retail V1. The package is platform-neutral:
it uses only the SQLite3 C API and Foundation.

## Layout

| Path | Contents |
| --- | --- |
| `Sources/CSQLite` | System library target: module map, umbrella header, vendored `sqlite3.h`. |
| `Sources/LumaStore` | Connection and statement wrappers, migrations, `Shop`, `OnboardingDraft`, the product catalog, the local cart, paid sales, the receipt read path, the `OnboardingStore`, `ProductStore`, `CartStore`, `SaleStore`, `BarcodeStore` and `StockStore` protocols, and the `LumaStore`
  actor. |
| `Tests/LumaStoreTests` | File-based tests for migrations, foreign keys, the shop singleton, draft persistence, the catalog, the cart, checkout, and serialized concurrent writes. |

## Guarantees

- Ordered migrations stored in `PRAGMA user_version`, each applied inside its
  own write transaction.
- `PRAGMA foreign_keys = ON`, `journal_mode = WAL`, `synchronous = FULL` and a
  `busy_timeout` configured on every open.
- One actor owns one connection: all reads and writes are serialized per
  database file. Multi-statement work uses `BEGIN IMMEDIATE`.
- Exactly one shop row. The schema enforces it with a `UNIQUE` singleton column
  and `CHECK (singleton = 1)`; the repository maps a second shop to
  `StoreError.shopAlreadyExists`.
- The onboarding draft is a single row updated with an upsert, so an
  interrupted setup resumes from the last saved step.
- Schema version 2 adds `product`, `product_unit`, `barcode`,
  `stock_movement` and `stock_balance`. Money is whole rupiah, quantities are
  64-bit thousandths, and a partial unique index keeps a barcode unique only
  among active rows so an archived code can be reused.
- Opening stock is one `opening` movement and the balance row written in the
  same transaction as the product, so no balance exists without its history.
- Every stock change goes through one writer, `StockWriter.apply`: it updates
  `stock_balance` and inserts the matching `stock_movement` in the caller's
  transaction. Opening stock, goods receipt (`receiveStock`), count correction
  (`correctStockCount`) and the sale path all use it, so a movement row cannot
  exist without the balance it describes, and the last `balance_after` always
  equals the stored balance. Sale may take the balance below zero; a count is
  the way it comes back.
- A receipt states its quantity in the selected unit and the writer converts it
  with that unit's `factor_thousandths`. A quantity that is not a whole
  alternative unit, not an exact base quantity, or that overflows is an input
  error: nothing is rounded into a movement.
- `unit_cost_rupiah` is the cost per base unit, whole rupiah. A per-unit price
  that does not divide evenly is rounded half-up once and only the integer is
  stored. A receipt without a cost keeps the last one, read from the newest
  `receipt` movement that carried a cost rather than from the product row.
- A count correction states the counted balance in base units, zero or more,
  and may close a negative balance. Its reason is required. A zero difference
  posts no movement. The request carries the balance the screen showed; if the
  stored balance moved meanwhile the write is refused with
  `StoreError.stockChangedSinceCount` so the owner recounts.
- History reads order by `event_at_ms` then `id`, and stay readable after the
  product is archived. `productsWithNegativeBalance` lists active products
  below zero for the epic 4 warning screen.
- Schema version 3 adds `cart_draft` and `cart_line`. A unique index allows one
  draft per shop, and one line per product and unit. Each line snapshots the
  unit price at insert time; the cart writes no stock and reserves nothing.
  Rows are created on the first mutation, so an empty cart stores nothing and
  the draft id stays stable through clear.
- Schema version 4 adds `sale`, `sale_line`, `payment` and `sale_counter`.
  Lines keep name, unit, price and gross snapshots and drop their product
  references if a product is removed. `sale.checkout_uuid` and the per-shop
  reference are unique. Checkout writes the sale, settlement, stock movements
  and balances, then clears the cart lines inside one transaction; a repeated
  checkout key returns the recorded sale without touching stock.
- Schema version 5 adds the receipt snapshot to `sale`: `shop_name` captured at
  checkout, plus `receipt_header` and `receipt_footer` which stay empty until
  4.4. A receipt is built from stored rows only. Sales written before v5 take
  the current shop name once, during the migration; that backfill is recorded
  here because it is the only write a receipt migration makes.
- Schema version 7 adds the sale side of the payment guard: a trigger refuses
  `UPDATE sale SET total_rupiah` when the row disagrees with
  `payment.amount_rupiah`. Version 6 only guarded the payment insert and update,
  so a direct sale rewrite could still desynchronize the pair.
- Schema version 8 adds `sale_line.unit_factor_thousandths`. A line already
  stored its base quantity; the factor lets a receipt read `2 dus` for the same
  row. Rows written before v8 are base-unit rows and default to 1000.
- Schema version 9 adds `sale_void`, the record of a full void (SAL-06): one
  row per sale (`sale_void_sale_unique`) holding the operation key that made it
  idempotent (`sale_void_operation_unique`), the trimmed reason, the void time
  and the shop-local `business_date` of the void. `sale.status` already allowed
  `voided` since v4, so nothing is added to `sale` and no money column moves: a
  void flips the status and keeps the sale, its lines and its payment row as the
  audit trail. The posting date of a void is its own, apart from the sale's.
- `voidSale` reverses stock from the original movements, not from today's
  balance: it reads `stock_movement` rows with kind `sale` and
  `source_reference = sale.reference`, then posts one `void` movement per
  original with the same magnitude and `source_reference` pointing at the
  reversed row. A line of the same product on another unit is another movement
  and comes back on its own.
- `product_unit` carries the units from the start of v2, so alternative units
  need no new column: `label`, `factor_thousandths`, `is_base`,
  `selling_price_rupiah` and `is_active` were already there, and
  `barcode.product_unit_id` already pointed a code at a unit. LR-3.2 uses them:
  the base unit is fixed once history exists, an alternative unit archives
  instead of deleting, and a cart line keeps its quantity in the selected unit.
  `UnitMath` in `LumaDomain` owns the conversion and the whole-unit rule.
- Schema version 6 adds the transaction discount and PPN to `sale`
  (`discount_type`, `discount_value`, `discount_amount_rupiah`,
  `tax_rate_basis_points`, `tax_base_rupiah`, `tax_amount_rupiah`),
  `allocated_discount_rupiah` to `sale_line`, and the pending selection plus the
  PPN snapshot to `cart_draft`. Sales written before v6 migrate with zero
  discount, PPN off and `tax_base_rupiah = subtotal_rupiah`. Three triggers keep
  `payment.amount_rupiah` equal to `sale.total_rupiah`:
  `payment_amount_matches_sale_insert` and `payment_amount_matches_sale_update`
  from v6 guard the payment side, and `sale_total_matches_payment_update` from
  v7 guards the sale side, so a direct writer or a later import cannot settle a
  sale with another amount from either direction.
  `confirmCartPricing` is the only path that moves an open cart onto new prices
  or a new setting, and only after the owner asked for it.
- `BarcodeStore.matchBarcode` resolves a scanned or typed code to an active
  product, an archived product or `unknown` in one read. The comparison is on
  the stored text, so leading zeros are preserved, an active product wins over
  an archived one holding the same code, and nothing is written.
- `CartDraft.emptied(id:updatedAt:)` produces the draft after a committed
  checkout. It lets the screen keep showing a saved sale when the follow-up cart
  read fails instead of reporting a failed save.
- Shrinking a line, or switching it to a larger unit, can leave a nominal
  discount above the new subtotal. That discount is dropped inside the same
  transaction, exactly like a removed line, and the draft returned by
  `setCartLineQuantity` or `setCartLineUnit` carries `discountDropped` so D14 can
  say so once (the unit-switch case closed the LR-3.2 finding in LR-3.4). The
  flag is not stored: a later read reports `false`, so a relaunch never shows a
  notice about a discount that is already gone, and a percentage discount never
  sets it.

## SQLite header provenance

`Sources/CSQLite/include/sqlite3.h` is the unmodified header from the
public-domain SQLite 3.45.1 amalgamation:

- Source: <https://www.sqlite.org/2024/sqlite-amalgamation-3450100.zip>
- `SQLITE_VERSION` 3.45.1, `SQLITE_VERSION_NUMBER` 3045001
- SHA-256 `41e066ccd4f89e938f136ceb48c996c54dc381b59fe566dea48864c3750b779e`

It is vendored because Linux hosts that only install the `libsqlite3-0`
runtime have no `sqlite3.h`. Apple platforms link the `libsqlite3` that ships
with the SDK, because the module map declares `link "sqlite3"`.

## Checks on Linux

`swift test` links `-lsqlite3`, which needs the development symlink that only
`libsqlite3-dev` provides. Without installing packages, point the linker at a
directory that contains a symlink to the runtime library:

```
link_dir=/tmp/luma-sqlite-link
mkdir -p "$link_dir"
ln -sf /usr/lib/x86_64-linux-gnu/libsqlite3.so.0 "$link_dir/libsqlite3.so"

cd Packages/LumaStore
swift test -Xlinker -L"$link_dir"
```

`scripts/linux-checks.sh` in the repository root does this for both packages
plus the SwiftUI syntax check. If `libsqlite3-dev` is installed instead, plain
`swift test` is enough.

## Xcode

`LumaRetail.xcodeproj` links this package as a local package dependency. No
generated file is required.
