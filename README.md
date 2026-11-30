# Luma Retail

Luma Retail is an offline-first iPhone point-of-sale app for Indonesian warungs.
V1 targets one owner and one store per installation.

## Repository layout

| Path | Responsibility |
| --- | --- |
| `LumaRetailApp` | SwiftUI scenes, navigation and feature presentation (app target sources). |
| `LumaRetail.xcodeproj` | Minimal Xcode project with one app target that links `LumaDomain`. |
| `Config/Info.plist` | App bundle metadata used through `INFOPLIST_FILE`. |
| `Packages/LumaDomain` | Portable Swift package for domain values and rules. Builds and tests on Linux without Apple device frameworks. |
| `Persistence` | Placeholder for SQLite migrations and repositories (LR-1.4 and later). |
| `Platform` | Placeholder for AVFoundation, Bluetooth, Files and contact adapters. |
| `Tests` | Placeholder for Apple integration and UI tests. |
| `TOOLCHAIN.md` | Pinned Swift toolchain, app target settings and recorded check results. |
| `XCODE-VERIFICATION.md` | Steps for Mac and iPhone verification, still outstanding. |
| `project.yml` | XcodeGen fallback that regenerates the project if the hand-written one fails. |

Reference documents (PRD, Technical Requirements, UI/UX brief, planning) live in
the shared Luma-Retail folder, outside this checkout.

## App shell

`LumaRetailApp` starts on a placeholder welcome screen (D01: Luma wordmark,
purpose line, `Mulai` and a disabled `Pulihkan cadangan`), then shows a bottom tab
shell with **Beranda**, **Produk**, **Penjualan** and **Pengaturan**. Each tab is
a placeholder with its primary action from the UI/UX brief: Jual Cepat, Tambah
produk, Jual Cepat and settings groups. The bundle identifier is the placeholder
`com.lumaretail.local`. See `TOOLCHAIN.md` for the recorded target settings.

## Working branches

- `foundation/lr-1-2`: portable `Packages/LumaDomain` package.
- `foundation/lr-1-3`: SwiftUI app shell with the welcome placeholder and the
  Beranda, Produk, Penjualan, Pengaturan tab shell.

## Portable checks

See `TOOLCHAIN.md` for the pinned Swift version, toolchain setup, the Xcode
configuration record and the exact commands. From a clean checkout:

```
export PATH=<project-local Swift toolchain>/usr/bin:$PATH
cd Packages/LumaDomain
rm -rf .build .swiftpm
swift build
swift test
```

SwiftUI sources only get a syntax check on Linux:

```
for f in $(find LumaRetailApp -name '*.swift' | sort); do
  swiftc -parse "$f" || echo "PARSE FAIL $f"
done
```
