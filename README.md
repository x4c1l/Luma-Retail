# Luma Retail

Luma Retail is an offline-first iPhone point-of-sale app for Indonesian warungs.
V1 targets one owner and one store per installation.

## Repository layout

| Path | Responsibility |
| --- | --- |
| `LumaRetailApp` | SwiftUI scenes, onboarding flow, navigation and feature presentation (app target sources). |
| `LumaRetail.xcodeproj` | Minimal Xcode project with one app target that links `LumaDomain` and `LumaStore`. |
| `Config/Info.plist` | App bundle metadata used through `INFOPLIST_FILE`. |
| `Packages/LumaDomain` | Portable Swift package for domain values and rules. Builds and tests on Linux without Apple device frameworks. |
| `Packages/LumaStore` | Local SQLite persistence: migrations, the shop singleton, the onboarding draft, the product catalog and the `LumaStore` actor. |
| `Persistence` | Placeholder for the remaining schema and repositories (later stories). |
| `Platform` | Placeholder for AVFoundation, Bluetooth, Files and contact adapters. |
| `Tests` | Placeholder for Apple integration and UI tests. |
| `scripts/linux-checks.sh` | One Linux run: SwiftUI parse check, `LumaStore` build and test, `LumaDomain` build and test. |
| `TOOLCHAIN.md` | Pinned Swift toolchain, app target settings and recorded check results. |
| `XCODE-VERIFICATION.md` | Steps for Mac and iPhone verification, still outstanding. |
| `project.yml` | XcodeGen fallback that regenerates the project if the hand-written one fails. |

Reference documents (PRD, Technical Requirements, UI/UX brief, planning) live in
the shared Luma-Retail folder, outside this checkout.

## App shell

The app resolves its launch state through `AppSession`: an existing shop opens
the tab shell, a saved onboarding draft resumes on its last step, and an empty
database starts at D01.

Onboarding collects a store name (required), an optional local phone number with
a consent toggle, and the initial PPN setting, which stays off by default. The
draft is written to SQLite on every step change, so a terminated setup resumes
after relaunch. Finishing setup stores the single shop row, clears the draft and
shows **Beranda**, **Produk**, **Penjualan** and **Pengaturan**. Beranda and the
`Toko` settings row display the persisted store name. Store name alone is enough
to finish setup; the phone number never leaves the device. `Pulihkan cadangan`
stays a disabled placeholder until story 5.2.

The bundle identifier is the placeholder `com.lumaretail.local`. See
`TOOLCHAIN.md` for the recorded target settings.

## Product catalog

D06 lists products sorted by name with a name or barcode search and an
Aktif/Arsip/Semua filter. D07 creates and edits a product with name, selling
price, base unit and barcode, and "Detail lainnya" opens the optional category,
base increment, opening balance and cost. D08 shows the summary, the balance and
the stock history, plus archive and restore.

Money is whole rupiah and quantities are thousandths of the base unit, both
stored as integers. Barcodes stay text, so a leading zero survives, and only one
active product in the shop can own a code: archiving releases it, restoring
takes it back when it is still free.

`ProductStore` in `Packages/LumaStore` is the seam the screens use; `LumaStore`
is its only conformance and the only database writer. Opening stock is written
as an `opening` movement plus the `stock_balance` row inside one transaction.
Camera scan is a later story (2.5).

## Local cart

D04 Beranda and the Penjualan tab both open D14 Jual Cepat. The screen searches
active products by name or barcode, adds one base increment per tap, merges a
repeated product into its existing line, edits the quantity, removes a line and
shows subtotal and total. `Lanjut bayar` is disabled while the cart is empty and
opens D16 Pembayaran.

Each line snapshots its unit price when it is added, so a later product price
change never changes an open cart. The product name, unit label, increment and
balance are read live from the catalog. The cart reserves no stock and never
blocks a negative balance.

`CartStore` in `Packages/LumaStore` is the seam, `LumaStore` is its only
conformance and the only writer. `CartMath` in `Packages/LumaDomain` owns the
line gross, half-up rupiah rounding and subtotal as pure functions with tests.
Schema version 3 adds one `cart_draft` row per shop plus `cart_line`, both
created on the first write, so an empty cart stores nothing.

## Paid sales

D16 shows the payable total and one tender: Tunai or QRIS. Cash saves when the
owner presses the button. QRIS needs an explicit "Pembayaran QRIS sudah
diterima" confirmation before the same button is enabled; Luma creates no QR and
does not check automatically. A zero total saves with no method and no tender.

One `BEGIN IMMEDIATE` writes the sale, its line snapshots, the settlement, one
`sale` stock movement per line and the new balance, then empties the cart. A
throw rolls all of it back. The sale reference is `LR-YYYYMMDD-NNNN`, sequential
per shop and store-local business day from `sale_counter`. Stock may go
negative: selling above the recorded balance still saves.

`checkout_uuid` is unique per shop. Reusing the key returns the recorded sale
with the same reference and never adds a row, movement or stock change, including
after relaunch. `SaleStore` is the seam; `LumaStore` stays the only writer.
D17 Struk is rendered only from the stored sale: shop name, reference, time,
line snapshots, subtotal, total and tender. Renaming the shop or repricing a
product never rewrites an old receipt. The Penjualan tab lists the newest sales
so a receipt can be reopened after a relaunch. Printing is still a disabled
action; it belongs to 4.5. Discount, tax and the full receipt template belong to
3.1 and 4.4.

## Working branches

- `foundation/lr-1-2`: portable `Packages/LumaDomain` package.
- `foundation/lr-1-3`: SwiftUI app shell with the welcome placeholder and the
  Beranda, Produk, Penjualan, Pengaturan tab shell.
- `foundation/lr-1-4`: local SQLite store plus the D01 to D04 onboarding flow.
- `foundation/lr-2-1`: product catalog schema, `ProductStore`, and the D06 to
  D08 product screens.
- `foundation/lr-2-2`: local cart schema, `CartStore`, `CartMath`, and the D04
  and D14 Jual Cepat flow.
- `foundation/lr-2-3`: sale, line, payment and counter schema, `SaleStore`, and
  the D16 payment flow.
- `foundation/lr-2-4`: receipt snapshot schema v5, `SaleSummary`, the D17 receipt
  and the Penjualan list.

## Portable checks

See `TOOLCHAIN.md` for the pinned Swift version, toolchain setup, the Xcode
configuration record and the exact commands. From a clean checkout:

```
export PATH=<project-local Swift toolchain>/usr/bin:$PATH
./scripts/linux-checks.sh
```

The script links SQLite through a project-local symlink because Lightsail has
the runtime library but no `libsqlite3-dev`. `Packages/LumaStore/README.md`
explains that step and the provenance of the vendored `sqlite3.h`.
