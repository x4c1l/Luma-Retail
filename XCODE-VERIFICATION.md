# Xcode and iPhone verification (LR-1.4 and LR-2.1)

The candidate was built, parsed and tested on Linux only. Nothing in this
document has been executed on Apple hardware yet. Patra runs these steps on the
Mac and sends the evidence back. Sections 2 to 7 cover the onboarding flow from
LR-1.4; section 8 covers the product catalog added by LR-2.1.

Record the result of every numbered step, including failures. A failed step is
useful; a skipped step is not.

## 1. Get the exact candidate

The candidate lives on branch `foundation/lr-2-1` and is not pushed. Use the
route below so the commit hash matches the handoff. Do not reuse an older clone
of `foundation/lr-1-3`: LR-2.1 commits on top of LR-1.4 at
`04fa9720d01ead978747dc1fec643b3634ec2356`.

Route A, git bundle, no remote and no push:

```
# on Lightsail, inside the checkout
git bundle create /tmp/luma-lr-2-1.bundle foundation/lr-2-1

# on the Mac, after transferring the file
git clone /path/to/luma-lr-2-1.bundle Luma-Retail
cd Luma-Retail
git switch foundation/lr-2-1
```

Route B, after an approved push:

```
git clone https://github.com/x4c1l/Luma-Retail.git
cd Luma-Retail
git switch foundation/lr-2-1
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

## 8. Evidence to return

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
- Any manual fix applied, as a diff, plus the reason.

Send the evidence to Miles for a fresh handoff. Do not push, merge or deploy.
