# Xcode and iPhone verification (LR-1.3)

The candidate was built and syntax-checked on Linux only. Nothing in this
document has been executed on Apple hardware yet. Patra runs these steps on the
Mac and sends the evidence back.

Record the result of every numbered step, including failures. A failed step is
useful; a skipped step is not.

## 1. Get the exact candidate

The candidate lives on branch `foundation/lr-1-3` and is not pushed. Use one of
the two routes below so the commit hash matches the handoff.

Route A, git bundle, no remote and no push:

```
# on Lightsail, inside the checkout
git bundle create /tmp/luma-lr-1-3.bundle foundation/lr-1-3

# on the Mac, after transferring the file
git clone /path/to/luma-lr-1-3.bundle Luma-Retail
cd Luma-Retail
git switch foundation/lr-1-3
```

Route B, after an approved push:

```
git clone https://github.com/x4c1l/Luma-Retail.git
cd Luma-Retail
git switch foundation/lr-1-3
```

Then confirm the candidate, and stop if it differs:

```
git rev-parse HEAD          # compare with the commit in the handoff
git status --short          # must print nothing
```

## 2. Check the tooling

```
xcodebuild -version           # expect Xcode 16 or newer for the iOS 18 SDK
xcrun simctl list devices available | head
```

If Xcode is older than 16, install a current Xcode before continuing. The
project declares `IPHONEOS_DEPLOYMENT_TARGET = 18.0` and
`swift-tools-version: 6.4`.

## 3. Open the project

```
open LumaRetail.xcodeproj
```

Expected: one target, `LumaRetailApp`, and a `LumaDomain` package under Package
Dependencies. If the project fails to open, or the package or sources are
missing, do not repair `project.pbxproj` by hand. Generate it instead:

```
brew install xcodegen
xcodegen generate
open LumaRetail.xcodeproj
```

Record which route was used. `project.yml` is the committed fallback spec.

## 4. Configure signing

1. Select the project, then target `LumaRetailApp`, then Signing & Capabilities.
2. Set Team to the personal team. Keep the bundle identifier `com.lumaretail.local`
   unless Xcode reports it as taken; if it must change, use
   `com.lumaretail.local.<something>` and record the value.
3. Leave Automatically manage signing enabled.
4. Connect the iPhone, unlock it, and trust the computer. Enable Developer Mode on
   the iPhone if iOS asks for it.

Common failures: no Apple ID added in Xcode Settings, device not in the team
profile, or the iPhone iOS version older than 18.0. For an older iPhone, either
use a device on iOS 18 or newer, or lower `IPHONEOS_DEPLOYMENT_TARGET` in the
project and the `platforms` entry in `Packages/LumaDomain/Package.swift` to the
device version, then record the decision.

## 5. Build

Command line first, so the log is easy to attach:

```
xcodebuild -project LumaRetail.xcodeproj \
  -scheme LumaRetail \
  -destination 'generic/platform=iOS' \
  -configuration Debug \
  build 2>&1 | tee ~/luma-lr13-xcodebuild.log
echo "exit=$?"
```

Exit code 0 is the pass condition. Save the last 40 lines plus any `error:` lines.

## 6. Run on the iPhone

1. Select the connected iPhone as the run destination.
2. Build and run with Cmd+R.
3. Walk the navigation path and capture a screenshot at each stop:
   - D01 welcome: Luma wordmark, purpose line, `Mulai` and disabled
     `Pulihkan cadangan`.
   - Tap `Mulai`: shell with four tabs `Beranda`, `Produk`, `Penjualan`,
     `Pengaturan`.
   - Beranda: `Jual Cepat` primary action; tapping it shows the "Segera hadir"
     alert.
   - Produk: `Tambah produk` primary action.
   - Penjualan: `Jual Cepat` primary action.
   - Pengaturan: five groups; tapping one pushes a placeholder detail and Back
     returns.
4. Rotate the device to landscape, then back. Portrait is the supported
   orientation, so landscape must not break the layout.
5. Set Settings > Accessibility > Display & Text Size > Larger Text to a large
   size, reopen the app, and capture one screenshot. Text must stay readable and
   no control clipped.

## 7. Evidence to return

- `git rev-parse HEAD` and `git status --short` output.
- `xcodebuild -version` output.
- `~/luma-lr13-xcodebuild.log` last 40 lines, with the exit code.
- iPhone model and iOS version.
- Six screenshots: welcome, shell, Beranda, Produk, Penjualan, Pengaturan detail.
- One large-text screenshot.
- Bundle identifier and signing team actually used.
- Any manual fix applied, as a diff, plus the reason.

Send the evidence to Miles for a fresh handoff. Do not push, merge or deploy.
