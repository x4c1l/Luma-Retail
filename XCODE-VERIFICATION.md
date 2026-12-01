# Xcode and iPhone verification (LR-1.4 to LR-3.4)

The candidate was built, parsed and tested on Linux only. Nothing in this
document has been executed on Apple hardware yet. Patra runs these steps on the
Mac and sends the evidence back. Sections 2 to 7 cover the onboarding flow from
LR-1.4, section 8 covers the product catalog from LR-2.1, section 9 covers the
local cart from LR-2.2, section 10 covers payment and checkout from LR-2.3,
section 10 covers the saved receipt from LR-2.4, section 11 covers barcode
scanning from LR-2.5, section 12 covers the discount and PPN flow from LR-3.1,
section 13 covers units and fractional quantities from LR-3.2, section 14
covers goods receipt and stock count correction from LR-3.3, and section 15
covers the full void from LR-3.4.

Record the result of every numbered step, including failures. A failed step is
useful; a skipped step is not.

## 1. Get the exact candidate

The candidate lives on branch `foundation/lr-3-4` and is not pushed. Use the
route below so the commit hash matches the handoff. Do not reuse an older clone
of an earlier branch: LR-3.4 starts from the accepted LR-3.3 candidate at
`11c685698fc1b79118425511a535879cb96d986e`, which sits on LR-3.2 at
`14c3fe89fde07b58b2bdbe84a3f770b6e573fe64`, which itself sits on LR-3.1 at
`957082e`.

Route A, git bundle, no remote and no push:

```
# on Lightsail, inside the checkout
git bundle create /tmp/luma-lr-3-4.bundle HEAD foundation/lr-3-4

# on the Mac, after transferring the file
git clone /path/to/luma-lr-3-4.bundle Luma-Retail
cd Luma-Retail
git switch foundation/lr-3-4
```

Route B, after an approved push:

```
git clone https://github.com/x4c1l/Luma-Retail.git
cd Luma-Retail
git switch foundation/lr-3-4
```

Then confirm the candidate, and stop if it differs:

```
git rev-parse HEAD          # compare with the commit in the handoff
git status --short          # must print nothing
```

## 2. Check the tooling

```
sw_vers -productVersion       # macOS version, goes into the evidence block
xcodebuild -version           # expect Xcode 16 or newer for the iOS 18 SDK
xcrun simctl list devices available | head
```

If Xcode is older than 16, install a current Xcode before continuing. The
project declares `IPHONEOS_DEPLOYMENT_TARGET = 18.0` and
`swift-tools-version: 6.4` in both packages.

## 3. Open the project

```
open LumaRetail.xcodeproj
```

Expected: one target, `LumaRetailApp`, and two local packages under Package
Dependencies: `LumaDomain` and `LumaStore`. `LumaStore` carries the `CSQLite`
system-library target that links the SDK's `libsqlite3`; no extra setup is
needed on macOS.

If the project fails to open, or a package or source is missing, do not repair
`project.pbxproj` by hand. Generate it instead:

```
brew install xcodegen
xcodegen generate
open LumaRetail.xcodeproj
```

Record which route was used. `project.yml` is the committed fallback spec and
already lists both packages.

## 4. Configure signing

1. Select the project, then target `LumaRetailApp`, then Signing & Capabilities.
2. Set Team to the personal team. Keep the bundle identifier `com.lumaretail.local`
   unless Xcode reports it as taken; if it must change, use
   `com.lumaretail.local.<something>` and record the value.
3. Leave Automatically manage signing enabled.
4. Connect the iPhone, unlock it, and trust the computer. Enable Developer Mode on
   the iPhone if iOS asks for it.

Personal Team note: a Personal Team provisioning profile expires about seven
days after it is issued, and an expired profile makes the installed build stop
launching. Keep the bundle identifier and team identical for every test update,
rebuild and reinstall when the app refuses to open, and back up the local
database before removing a test installation (Technical Requirements §8 step 4).

Common failures: no Apple ID added in Xcode Settings, device not in the team
profile, or the iPhone iOS version older than 18.0. For an older iPhone, either
use a device on iOS 18 or newer, or lower `IPHONEOS_DEPLOYMENT_TARGET` in the
project and the `platforms` entry in both `Package.swift` files to the device
version, then record the decision.

## 5. Build

Command line first, so the log is easy to attach:

```
xcodebuild -project LumaRetail.xcodeproj \
  -scheme LumaRetail \
  -destination 'generic/platform=iOS' \
  -configuration Debug \
  build 2>&1 | tee ~/luma-lr14-xcodebuild.log
echo "exit=$?"
```

Exit code 0 is the pass condition. Save the last 40 lines plus any `error:` lines.

## 6. Run on the iPhone

1. Select the connected iPhone as the run destination.
2. Build and run with Cmd+R. Expect a short `Menyiapkan Luma...` state, then D01.
3. Walk the onboarding path and capture a screenshot at each stop:
   - D01 welcome: Luma wordmark, purpose line, `Mulai` and a disabled
     `Pulihkan cadangan` that stays a placeholder.
   - Tap `Mulai`: D02 Profil toko with `Langkah 1 dari 2`, `Nama toko`, the
     optional `Nomor telepon`, the phone consent toggle and `Lanjut`.
   - Tapping `Lanjut` with an empty name keeps the screen and shows the inline
     error. Type a name and continue to D03.
   - D03 Pengaturan awal: `Indonesia · Rupiah`, `Tambahkan PPN` off by default,
     and the rate field only appears after the toggle is turned on.
   - `Mulai jualan`: D04 Beranda with the store name as the navigation title,
     `Jual Cepat` and the rest of the tab shell.
   - Pengaturan tab: the `Toko` row shows the same store name.
4. Resume check: quit the app from the app switcher while on D03, relaunch, and
   confirm it reopens on D03 with the typed name, phone and PPN values intact.
   Then quit on D02, relaunch, and confirm it reopens on D02.
5. Persistence check: finish onboarding, force quit, relaunch, and confirm the
   app opens directly on Beranda with the store name, without showing
   onboarding again.
6. Rotate the device to landscape, then back. Portrait is the supported
   orientation, so landscape must not break the layout.
7. Set Settings > Accessibility > Display & Text Size > Larger Text to a large
   size, reopen the app, and capture one screenshot of D02 and one of Beranda.
   Text must stay readable and no control clipped.

## 7. Product catalog on the iPhone (LR-2.1)

Run this after the onboarding checks, on the same install. No camera scan and no
cart are in scope; both belong to later stories.

1. Open the Produk tab on a store with no products. Expect `Belum ada produk`
   with helper text and a `Tambah produk` button. Capture the screenshot.
2. Tap `Tambah produk`. D07 must show `Nama produk`, `Harga jual (Rp)`,
   `Satuan dasar` and `Barcode`, with `Detail lainnya` collapsed.
3. Fill name `Kopi Bubuk`, price `25000`, unit `bungkus`, barcode
   `089686010123`. Open `Detail lainnya`, set category `Minuman`, opening
   balance `12`, opening cost `18000`, increment `1`. Save.
4. D06 row shows `Rp25.000`, `12 bungkus` and the barcode. Open it: D08 shows
   the summary, `Biaya terakhir Rp18.000` with source `Saldo awal`, and one
   movement `Saldo awal +12` with `Saldo 12 bungkus` and a date.
5. Search `kopi` and then `0896`. Both return the product. Search `tidak ada`
   and confirm the `Produk tidak ditemukan` state. Clear the search.
6. Duplicate barcode: add a second product with the same barcode. Expect the
   inline error `Barcode 089686010123 sudah dipakai produk aktif lain.`, the
   sheet still open, and the typed values intact. Change the code and save; the
   retry must succeed.
7. Leading zero: add a product with barcode `0001234567890`, force quit the app,
   relaunch, search `000123`. The row and D08 must still show the leading zeros.
8. Edit the first product: change the name and price only. Save, reopen D08 and
   confirm the balance is still `12 bungkus` and the movement count is still 1.
9. Archive from the D08 menu, confirm the dialog. The product leaves `Aktif` and
   appears under `Arsip`. Open it, use `Pulihkan produk`, and confirm it returns
   to `Aktif` with its history intact.
10. Conflict on restore: archive the product again, create another product with
    its barcode, then restore the archived one. Expect
    `Barcode <code> sudah dipakai produk aktif lain.` and the product staying
    archived.
11. Enable Airplane Mode, then repeat one create, one search, one edit and one
    archive/restore. Everything must work locally with no network.
12. Set Larger Text to a large size, reopen Produk and one D08, and capture a
    screenshot of each. Text must stay readable and no control clipped.

## 8. Local cart on the iPhone (LR-2.2)

Run this after the product checks, on the same install, with at least one active
product. No camera scan, discount, stock deduction or payment save is in scope.

1. From Beranda, tap `Jual Cepat`. D14 opens as a sheet with the search field,
   an empty-cart state and `Lanjut bayar` disabled. Capture the screenshot.
2. Search `kopi`. The active product appears with its price per unit and current
   balance. Tap `Tambah`. The line appears with quantity `1`, the unit label,
   the row total, and subtotal and total equal that row.
3. Tap `Tambah` again for the same product. The line quantity becomes `2`; no
   second line appears for the same unit. Row total, subtotal and total double.
4. Change the quantity in the text field to `3` and dismiss the keyboard. The
   row total, subtotal and total update. Enter `0` and expect
   `Kuantitas minimal 1 <unit>.` with the previous quantity kept. Enter a value
   off the increment (for example `0,25` on a 1-unit product) and expect the
   multiple error.
5. Add a second active product. Two lines show in the order they were added.
   Remove the second line with the trash button; the cart returns to one line
   and the totals match.
6. Search a full barcode, a barcode fragment and a name. All three find the
   product. Search text that matches nothing and expect the no-results message.
7. Change the price of a product that is already in the cart from Produk, then
   reopen D14. The row keeps the snapshotted price and the same total; the name
   follows the edit.
8. Force quit the app and relaunch. Open Jual Cepat from Beranda. The draft and
   totals are the same as before the quit. Close the sheet, open Penjualan, tap
   `Jual Cepat`, and confirm the same draft. Capture the restored cart.
9. Archive a product that is in the cart from Produk. Reopen D14: the line is
   still readable and removable, marked `Produk diarsipkan`, and `Lanjut bayar`
   stays available. Remove the line.
10. With an empty cart, `Lanjut bayar` stays disabled. Add one line, tap
    `Lanjut bayar`, and confirm the placeholder explains that payment arrives
    later; nothing is saved.
11. Tap the trash control in the toolbar, confirm `Kosongkan keranjang`, and
    expect the empty state with zero totals.
12. Enable Airplane Mode and repeat one search, one add, one quantity edit and
    one remove. Everything must work locally with no network.
13. Set Larger Text to a large size, reopen D14 with items, and capture a
    screenshot. Text must stay readable, the quantity controls must stay at
    least 44 pt, and no control may be clipped.

## 9. Payment and checkout on the iPhone (LR-2.3)

Run this after the cart checks, on the same install, with at least one active
product with a balance. No discount, tax, receipt or printing is in scope.

1. Add two units of a product to the cart and tap `Lanjut bayar`. D16 shows the
   total prominently and the Tunai/QRIS choice. Capture the screenshot.
2. Keep Tunai selected and tap `Simpan penjualan tunai`. Expect a saving state
   that refuses a second tap, then `Penjualan tersimpan` with a reference like
   `LR-YYYYMMDD-0001` and the total. Capture it, tap `Selesai`, and confirm D14
   is empty with `Lanjut bayar` disabled.
3. Open the product in Produk. The balance dropped by the sold quantity and the
   history shows one `Penjualan` movement with the sale reference, the correct
   before and after values, and no second movement. Capture it.
4. Add one unit and choose QRIS. The save button must stay disabled until
   `Pembayaran QRIS sudah diterima` is on; with the toggle off, capture the
   disabled state. Turn it on, save, and confirm the reference continues with
   `-0002`.
5. Sell more than the recorded balance. The sale must save and the balance must
   become negative; the D06 indicator follows. Capture it.
6. Set a product price to zero, add it, and pay. D16 must show no method choice
   and `Simpan transaksi Rp0`; the saved reference and zero total appear.
7. Failure/retry: enable Airplane Mode and repeat one cash sale. It must still
   save locally. If a write fails (for example by forcing the app to quit while
   saving), reopening must show either the completed sale reference on retry or
   the untouched cart, never a second sale.
8. Force quit right after a successful sale, relaunch, and confirm the cart is
   still empty and the saved reference is not repeated by a later sale.
9. Set Larger Text to a large size, reopen D16, and capture it. The total, the
   method control, the QRIS toggle and the save button must stay readable with
   44 pt targets.

## 10. Saved receipt on the iPhone (LR-2.4)

Run this on the same install, after at least one paid sale. The receipt must be
readable without a printer.

1. Finish a cash sale from D14. On the saved screen tap `Lihat struk`. D17 must
   show the shop name, reference, transaction time, each line with quantity and
   unit, prices, subtotal, total and `Tunai`. Capture it.
2. Tap `Cetak struk`. It must stay disabled and the note must say printing comes
   later. No print dialog may appear. Capture the disabled state.
3. Tap `Selesai`. Expect D14 with an empty cart and `Lanjut bayar` disabled.
4. Open the Penjualan tab. The sale must appear with reference, time, total and
   method. Capture the list. Tap the row and capture the receipt.
5. Force quit the app, reopen it, and open Penjualan and then the same receipt.
   Reference, lines and totals must be identical. Capture it.
6. Rename the shop in Pengaturan, then reopen the old receipt. The shop name on
   the receipt must stay the old one. Capture both screens.
7. Change a product price in Produk, then reopen an old receipt. Line prices and
   totals must stay the saved values. Capture it.
8. Create a zero-total sale (price 0) and open its receipt. The method row must
   read `Tanpa pembayaran`, not a blank or a wrong method.
9. Add a product to the cart, then try to change its increment in the product
   form. The change must be refused with the Indonesian message and the cart
   line must stay unchanged. Empty the cart and confirm the increment can then
   be changed. Capture both outcomes.
10. Set Larger Text to a large size, reopen D17, and capture it. The total,
    lines and buttons must stay readable with 44 pt targets.

## 11. Barcode scan on the iPhone (LR-2.5)

This is the first story that touches the camera, so these steps carry the most
device risk. Run them on a physical iPhone. The simulator has no camera and will
show the manual field only.

1. Open Beranda. Tap `Scan barcode`. The first run must show the iOS camera
   permission prompt with the text "Kamera dipakai untuk memindai barcode
   produk. Gambar tidak disimpan dan tidak dikirim.". Allow it.
2. While the camera runs, hold an EAN-13 product barcode inside the aiming
   frame. Exactly one unit must be added to the cart, and the green banner must
   name the product and the quantity. Keep the barcode in the frame for five
   seconds: no second unit may be added.
3. Move the barcode out of the frame for three seconds, then hold it in the
   frame again. The second unit must be added.
4. Scan an EAN-8 and a Code 128 label of other products. Each must add its own
   line. Scan a UPC-E label if one is available and record whether it is read.
5. Scan a barcode that belongs to no product. The screen must offer `Tambah
   produk` and `Scan lagi`. `Tambah produk` must open D07 with the code already
   in the Barcode field; save it and confirm the product appears in D06 with the
   same digits, leading zero included.
6. Scan a barcode whose product is archived (archive it in D08 first). The
   screen must name the product, say it is archived, and add nothing.
7. Type the same code by hand into the manual field on the same screen. It must
   resolve to the same product as the camera, with the same leading zero. Then
   type a code with a leading zero that drops the zero: it must not match.
8. With a sale open, tap `Scan barcode` in D14 Keranjang and repeat step 2: the
   unit must land on the existing line, not a new one.
9. Open D06 Produk, tap the scan button in the toolbar and scan a known code:
   the app must open that product detail. Scan an unknown code: D07 must open
   prefilled, and the list must stay on D06 after cancelling.
10. Open D07, tap the scan icon beside the Barcode field, scan a label: the
    field must fill with the digits and no product may be added to the cart.
11. Use the torch button (device with flash) and the zoom slider. Both must
    change the preview; scanning must still work with the torch on.
12. Press the side button to lock the phone while the scan screen is open, then
    unlock. The camera indicator must go off while the app is inactive and come
    back when it is active again. Close the screen with `Tutup`: the camera
    indicator must go off.
13. Deny camera access in Settings, iOS Settings > Luma > Camera, then reopen the
    scan screen. The screen must explain that the camera is denied and the sale
    must still complete through the manual field.
14. With the largest Dynamic Type size, check that the context label, the
    banners and the manual field stay readable and that the `Tambah produk` and
    `Scan lagi` buttons stay reachable.
15. Record which formats the device really read: EAN-13, EAN-8, UPC-E, Code 128,
    and whether UPC-A arrived as EAN-13 with a leading zero. `Packages/LumaStore`
    proves the lookup; only the device proves the symbology.

## 12. Discount and PPN on the iPhone (LR-3.1)

Run this on the same install, after at least two active products with known
prices. These steps carry the money risk of the story: every number below is
also covered by Linux tests, but only the device proves the screens.

1. At D03 Pengaturan awal, leave `Tambahkan PPN` off and finish setup. Beranda
   opens with no tax anywhere. Capture D03.
2. Pengaturan > `Penjualan dan struk`. The toggle is off and no rate field is
   shown. Turn it on, type `11`, tap `Simpan setelan`, and expect
   `PPN 11% berlaku untuk penjualan berikutnya.` Capture both states.
3. Type `100,5` and then `11,555`. Both must show
   `Masukkan tarif antara 0 dan 100, maksimal dua angka desimal.` and leave the
   save button disabled. Type `11` again and confirm the button re-enables.
4. Build the worked fixture: add one product priced Rp10.000. Open `Diskon`,
   keep `%`, type `10`. The preview must read `Diskon Rp1.000` and
   `Total setelah diskon Rp9.990`, because the 11% PPN is charged on the
   discounted base. Tap `Simpan`.
5. Back on D14 the discount row shows `-Rp1.000` with `Diskon 10%`, the PPN row
   shows `PPN (11%) Rp990`, and `Total` reads `Rp9.990`. Capture it; this is the
   acceptance fixture of the story.
6. Tap `Ubah diskon`, switch the segment to `Rp`, and type `1.000`. The preview
   and the saved total must both stay `Rp9.990`. Confirm the first choice is
   replaced, not added.
7. Tap `Ubah diskon` and clear the field. Saving removes the discount row and the
   total returns to `Rp11.100`. Then reopen it, type `10.001` in `Rp`: expect
   `Diskon tidak boleh melebihi subtotal.` and a disabled `Simpan`. Type `101` in
   `%` for `Diskon persen harus antara 0 dan 100.`. Both must leave the total
   unchanged. Capture both messages.
8. Empty the cart, then add one product priced Rp6.000 and one priced Rp4.000
   and apply `10%`. The discount is Rp1.000 and the two line shares add up to it
   exactly. Pay by Tunai and capture D16 before saving: the total is `Rp9.990`,
   with `Diskon -Rp1.000` and `PPN (11%) Rp990` above it.
9. Save, then open the receipt from D16 and again from Penjualan. Both must show
   `Diskon 10%` and `PPN (11%)` rows and the same total. Capture it.
10. 100% discount: add Rp10.000, tap `Ubah diskon`, `%`, type `100`. The total
    becomes `Rp0` and D16 shows no method choice with `Simpan transaksi Rp0`.
    Save and open the receipt: discount `-Rp10.000`, total `Rp0`, method
    `Tanpa pembayaran`. Capture both.
11. Old receipt check: reopen the receipt from step 9 after step 10. It must be
    unchanged. Then set PPN to off in Pengaturan and reopen it again: still
    unchanged, with its stored rate and tax. Capture it.
12. Repricing review: add a product to the cart, go to Produk and change that
    product's price, then reopen D14. The row keeps the old price, the total is
    unchanged and an amber banner says
    `Harga berubah untuk … Periksa ulang lalu konfirmasi total sebelum dibayar.`
    with `Konfirmasi total baru`. `Lanjut bayar` must be disabled. Capture it.
13. Tap `Konfirmasi total baru`. The line takes the new price, the total
    recalculates with the discount and PPN, and `Lanjut bayar` re-enables. The
    cart still holds the same lines.
14. Tax review: with a cart open, change the PPN setting in Pengaturan and reopen
    D14. The banner must say `Setelan PPN berubah.`, the total must not move, and
    `Lanjut bayar` must stay disabled until `Konfirmasi total baru` is pressed.
    Capture both states.
15. Confirm `StoreError.pricingReviewPending` never reaches the screen as a bare
    error: with the banner showing, the pay button is disabled, so D16 cannot be
    opened on a stale total.
16. Set Larger Text to a large size and capture D15 opened from D14, plus D14
    with the discount and PPN rows. The preview, the segment control, the fields
    and the rows must stay readable with 44 pt targets and nothing clipped.

## 13. Units and fractional quantities on the iPhone (LR-3.2)

These steps carry the stock risk of the story. Every number is also covered by
Linux tests, but only the device proves the screens and the picker.

1. Create a product `Kopi Bubuk` with base unit `bungkus`, selling price
   Rp2.000, opening stock 100. Open D08 and confirm the unit row
   `bungkus` carries the `Dasar` badge and no unit actions.
2. Tap `Tambah satuan`. Type `dus`, factor `40`, price `38.000`, barcode
   `8990001`. The preview must read `1 dus = 40 bungkus` before saving.
   Capture the sheet with the preview, then the D08 unit list.
3. Add a second unit with the same name `DUS`. Expect
   `Satuan DUS sudah ada di produk ini.` and the sheet staying open. Then try
   factor `0` and factor `-1`: both must be refused with a factor message.
   Capture one.
4. Add a third unit with factor `10` and no price. D08 must show
   `Tidak dijual, hanya untuk hitung stok`, and D14 must not offer it.
5. Add a unit whose barcode is `8990001`. Expect
   `Barcode 8990001 sudah dipakai produk aktif lain.` Capture it.
6. Back on D14: add one bungkus from the search row. The row has no unit picker
   and the stepper counts bungkus. Then open the row picker and choose `dus`.
   The quantity must not silently change: 1 bungkus is not a whole number of
   boxes, so expect `Satuan dus hanya bisa dijual dalam jumlah bulat.`
   Capture the message.
7. Clear the row, add one dus, and confirm the row reads `1 dus`, the price
   `Rp38.000 per dus`, and the subtotal `Rp38.000`. Tap `+`: `2 dus`,
   `Rp76.000`. Capture it.
8. Round trip: with `2 dus` on the line, type `40` in the field for that row
   after switching it back to bungkus. `40 bungkus` is exactly `1 dus`, so
   switching to dus afterwards must show `1 dus` at the dus price.
9. Two lines, one product: add 2 bungkus and 1 dus. Two rows must exist, one
   per unit, with subtotal `Rp4.000 + Rp38.000`. Capture it.
10. Stock check: pay the two-line cart by Tunai and open D08. The `Penjualan`
    movement must read `−42` with the balance `58`, because 2 bungkus plus 1
    dus is 42 bungkus. The receipt must show `2 bungkus` and `1 dus` lines with
    their own prices.
11. Fractional base unit: create a product `Gula` with base unit `kg`,
    `Kelipatan jual` `0,5`, price Rp10.000, opening stock 2. Add `0,5 kg` from
    the cart and pay. D08 must book `−0,5` and leave `1,5 kg`; the receipt must
    read `0,5 kg`. Then repeat the LR-3.1 fixture: two lines of `0,5 kg` at
    Rp10.000/kg give subtotal `Rp10.000`, a 10% discount gives `Rp1.000`, PPN
    11% gives `Rp990`, total `Rp9.990`. Capture D14 and the receipt.
12. Add `0,25 kg` on the Gula product with increment `0,5`: expect
    `Kuantitas harus kelipatan 0,5 kg.` and no change to the line.
13. Edit the `dus` unit price to `40.000` while a dus line sits in the cart:
    D14 must show the amber repricing banner and keep the old row price until
    `Konfirmasi total baru`. Capture it.
14. Open the picker on a cart line that uses `dus` and confirm `Kosongkan` or
    archiving is refused: go to D08 and try `Arsipkan satuan` for `dus` while
    that line exists. Expect `Satuan ini masih dipakai di keranjang.` Capture
    it, then empty the cart and archive the unit.
15. After archiving, D14 must not offer `dus` in the picker for that product,
    and the old receipt from step 10 must still read `1 dus` at the old price.
    Capture both.
16. Base unit lock: on a product with a sale, open D08 and confirm the note
    `Satuan dasar terkunci karena produk sudah punya riwayat stok.` and that
    D07's `Satuan dasar` and `Kelipatan jual` fields are disabled. Capture it.
17. Scan flow: scan the base barcode for a product with two units. One scan must
    add one base increment (not one box) and the row must still offer the
    picker. Capture the added banner and the row.
18. Set Larger Text to a large size and capture D08 with three units, D09 with
    the preview, and D14 with a dus row and the picker open. Nothing may clip.

## 14. Goods receipt and count correction on the iPhone (LR-3.3)

These steps carry the stock risk of the story: one write path, the cost per
base unit, and the count that must not overwrite a newer sale. The same numbers
run as Linux tests; the device proves the two sheets and the history rows.

1. Create `Kopi Bubuk` with base unit `bungkus`, price Rp2.000, and no opening
   stock. Add unit `dus`, factor `40`, price `100.000`. D08 must show stok `0`.
2. Tap `Terima stok`. Choose `dus`, quantity `1`, biaya `120000`, supplier
   `CV Sumber Makmur`, catatan `Nota 001`. Before saving, the sheet must read
   `Setara 40 bungkus`. Capture the sheet, then save.
3. D08 must show stok `40 bungkus`, `Biaya terakhir Rp3.000`, and a
   `Terima stok` movement with `+40`, saldo `40`, biaya `Rp3.000 per bungkus`,
   supplier `CV Sumber Makmur`. Capture D08.
4. Receive again with quantity `10` in `bungkus` and the biaya field empty.
   The newest movement must still carry `Rp3.000 per bungkus`; saldo `50`.
   Capture it.
5. Rounding: add unit `pak` with factor `3`, then receive `1 pak` at biaya
   `10001`. The movement must show `Rp3.334 per bungkus` (half-up, stored once).
   Capture it.
6. Tap `Koreksi stok`. Saldo sistem must read `53`. Type hasil hitung `51` and
   alasan `Hitung ulang rak depan`. The sheet must preview selisih `−2` before
   saving. Capture the sheet, save, and confirm a `Koreksi stok` movement with
   `−2`, saldo sebelum `53`, saldo sesudah `51`, and the reason.
7. Stale-balance guard: open `Koreksi stok`, note the saldo, then cancel and
   sell stock from Penjualan so the saldo moves. Reopen the sheet and confirm
   the system balance is the new one. The in-flight refusal itself is covered
   by `testCountRefusesWhenTheBalanceChangedSinceTheSheetOpened`, because one
   window cannot hold the sheet open and sell at the same time. Record that
   reason when the step is reported.
8. Negative balance: sell 60 `bungkus` when the saldo is `51`. D08 and D06 must
   mark the product `Stok minus`, and D08 must read `−9 bungkus` in amber.
   Then open `Koreksi stok`, hasil hitung `0`, alasan `Barang habis`, and save.
   The movement must close the balance to `0` with delta `+9`. Capture D06, D08
   before, and D08 after.
9. Zero difference: open `Koreksi stok`, type the saldo that D08 shows, and
   save. The sheet must close and the history must gain no movement. Capture
   D08 before and after with the same movement count.
10. Archived product: archive the product, then open D08 from the `Arsip`
    filter. The full history must still render and the quick stock actions must
    be hidden. Capture it.
11. Set Larger Text to a large size and capture D10, D11 and D08. Nothing may
    clip and the save button must stay reachable.

## 15. Full void on the iPhone (LR-3.4)

These steps carry the money risk of the story: the sale keeps every rupiah it
was saved with, and only the status and the stock come back. The same numbers
run as Linux tests; the device proves the two screens and the sheet.

1. Fresh install, shop `Warung Bu Sari`, time zone `Asia/Jakarta`, PPN off.
   Create `Kopi Bubuk` with base unit `bungkus` and price `10.000`, opening
   stock `100`.
2. Sell `3 bungkus` for cash. Note the reference and the total `Rp30.000` on
   D17. Leave the Penjualan tab and open the row again: D18 must show
   `Pembayaran Tunai`, `Dibayar Rp30.000`, `Total transaksi Rp30.000` and
   `Stok kembali 3 bungkus Kopi Bubuk`. Capture D18.
3. Change the balance before voiding: sell `20 bungkus` from the same product,
   then open the first sale from the Penjualan list and tap
   `Batalkan transaksi`. The confirmation must name `Total Rp30.000` and
   `Stok kembali: 3 bungkus Kopi Bubuk`, and the cash note must say the money is
   returned by the owner outside the app. Capture the sheet with the confirm
   button disabled and no reason typed.
4. Type the reason `Pembeli batal` and confirm. D18 must switch to
   `Transaksi dibatalkan`, show the time and the reason, keep every original
   amount, and hide the void button. Capture it.
5. D08 for `Kopi Bubuk` must gain a `Pembatalan` movement of `+3` with saldo
   before `77` and saldo sesudah `80`: the reversal uses the three bags of the
   original sale, not the balance of today. The second sale stays untouched.
   Capture D08.
6. Back on the Penjualan tab the row must read `Batal` in amber and keep the
   total `Rp30.000`. Capture D20. Open D17 through `Lihat struk`: the receipt
   must show the `Batal` marker with the reason, and every original line and
   total must still be readable. Capture D17.
7. Idempotency cannot be produced by tapping twice, because the button is gone
   after the first void. It is covered by
   `testARepeatedOperationKeyReturnsTheRecordedVoid` and
   `testASecondVoidWithADifferentKeyIsRejected`; record that reason.
8. Zero-total sale: sell `1 bungkus` with a `100%` discount, no payment method,
   save, then void it. D18 must void it and D08 must return the stock. Capture
   both.
9. Empty reason: open another paid sale, tap `Batalkan transaksi`, clear the
   field, and confirm the button stays disabled. Capture the sheet.
10. Relaunch the app and reopen the voided sale. The `Batal` marker, the reason
    and the original total must survive. Capture it.
11. Set Larger Text to a large size and capture D18 and the confirmation sheet.
    Nothing may clip and the confirm button must stay reachable.
12. Last cost locked by a receipt (carried from the LR-3.3 audit): open D07 for
    `Kopi Bubuk` after step 2 of section 14 and confirm `Biaya terakhir` is
    shown but cannot be typed into, with the helper that says the number
    follows the last receipt and is corrected by recording a new one. Edit the
    price and save: the cost must stay the receipt's number. Then open a product
    whose cost was typed by hand and confirm the field is still editable.
    Capture both.

## 16. Evidence to return

- `git rev-parse HEAD` and `git status --short` output.
- `sw_vers -productVersion` and `xcodebuild -version` output.
- `~/luma-lr14-xcodebuild.log` last 40 lines, with the exit code.
- iPhone model, iOS version and iOS build number.
- Bundle identifier, signing team and the installed build number. Read it back
  from the built app, not from the project:
  `plutil -p <path to LumaRetailApp.app/Info.plist> | grep -E 'CFBundleShortVersionString|CFBundleVersion'`.
  Expect `0.1.0` (`MARKETING_VERSION`) and `1` (`CURRENT_PROJECT_VERSION`).
- Screenshots: D01, D02, D03 with PPN on, D04 Beranda, Pengaturan `Toko` row,
  plus the D03 and D02 resume screenshots and the two large-text shots.
- Screenshots for LR-2.1: D06 empty, D06 with search results, D07 with
  `Detail lainnya` open and the duplicate-barcode error, D08 with history, D08
  archived, the restore conflict, and the two large-text shots from step 12.
- Screenshots for LR-2.2: D14 empty from Beranda, D14 with one and two lines,
  the invalid-quantity message, the restored cart after force quit, the archived
  product line, and the large-text cart from step 13.
- Screenshots for LR-2.3: D16 with the total and methods, the saved reference,
  D14 empty after checkout, the `Penjualan` movement in D08, the disabled QRIS
  save, the negative balance after selling above stock, a zero-total sale, and
  the large-text payment screen.
- Screenshots for LR-2.5: D12 with the camera preview and aiming frame, the
  permission prompt, the green added banner after one scan, the same screen
  after holding the barcode for five seconds, the unknown-code banner with
  `Tambah produk` and `Scan lagi`, D07 prefilled from a scan, the archived
  banner, the denied-camera state with a completed manual sale, and the
  large-text scan screen. Record each symbology the device actually read.
- Screenshots for LR-2.4: D17 with a saved receipt, the disabled `Cetak struk`,
  the Penjualan list, the receipt after a relaunch, the old shop name after a
  rename, the old line price after a reprice, a zero-total receipt, the refused
  increment change with a cart line, and the large-text receipt.
- Screenshots for LR-3.2: D08 with the `1 dus = 40 bungkus` preview and unit
  list, the duplicate-label and zero-factor errors, the refused unit switch,
  D14 with a dus row and the picker open, the two-line cart on two units, D08
  after the sale showing `−42` and `58`, the `0,5 kg` sale and receipt, the
  two-line fractional fixture with discount and PPN, the repricing banner after
  a unit price edit, the refused archive and the archived unit disappearing
  from the picker, the locked base unit in D07/D08, a scanned sale, and the
  large-text shots from step 18.
- Screenshots for LR-3.1: D03 with PPN off, D22 `Penjualan dan struk` off and
  on, the invalid PPN rate message, D15 with the `%` preview of the fixture, D14
  with the discount and PPN rows and the total, D15 with the `Rp` preview of the
  same value, both invalid-discount messages, D16 with discount and tax and the
  saved receipt, the zero-total sale with no method, the old receipt after a
  setting change, the repricing banner with `Lanjut bayar` disabled, the cart
  after `Konfirmasi total baru`, the tax review banner, and the large-text D15
  and D14.
- Screenshots for LR-3.3: D08 with stok `0`, D10 with `dus`, `1` and
  `Setara 40 bungkus`, D08 after the receipt with `+40` and
  `Rp3.000 per bungkus`, the receipt without a cost keeping `Rp3.000`, the
  `pak` rounding movement at `Rp3.334`, D11 with selisih `−2`, the `Koreksi
  stok` row, D06 and D08 with `Stok minus`, D08 after the negative balance is
  closed, D11 with a zero difference and the unchanged history, D08 for the
  archived product with history, and the large-text D10, D11 and D08.
- Screenshots for LR-3.4: D18 with the payment and stock facts, the
  confirmation sheet with the confirm button disabled, D18 after the void, the
  `Pembatalan` movement in D08 with `+3` against the changed balance, D20 with
  the `Batal` row, D17 with the marker and the original values, the zero-total
  void, the sheet with a cleared reason, the voided sale after a relaunch, and
  the large-text D18 and confirmation sheet.
- Any manual fix applied, as a diff, plus the reason.

Send the evidence to Miles for a fresh handoff. Do not push, merge or deploy.
