# Xcode and iPhone verification (LR-1.4)

The candidate was built, parsed and tested on Linux only. Nothing in this
document has been executed on Apple hardware yet. Patra runs these steps on the
Mac and sends the evidence back.

Record the result of every numbered step, including failures. A failed step is
useful; a skipped step is not.

## 1. Get the exact candidate

The candidate lives on branch `foundation/lr-1-4` and is not pushed. Use the
route below so the commit hash matches the handoff. Do not reuse an older clone
of `foundation/lr-1-3`: LR-1.4 commits on top of `aa8d331`.

Route A, git bundle, no remote and no push:

```
# on Lightsail, inside the checkout
git bundle create /tmp/luma-lr-1-4.bundle foundation/lr-1-4

# on the Mac, after transferring the file
git clone /path/to/luma-lr-1-4.bundle Luma-Retail
cd Luma-Retail
git switch foundation/lr-1-4
```

Route B, after an approved push:

```
git clone https://github.com/x4c1l/Luma-Retail.git
cd Luma-Retail
git switch foundation/lr-1-4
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

## 7. Evidence to return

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
- Any manual fix applied, as a diff, plus the reason.

Send the evidence to Miles for a fresh handoff. Do not push, merge or deploy.
