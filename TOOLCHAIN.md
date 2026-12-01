# Toolchain, app target and portable checks

Pinned for the local foundation candidates (LR-1.2 and LR-1.3). Re-check before
reuse on a new machine.

## Host

- Ubuntu 24.04.4 LTS (Noble), kernel 7.0.0-1012-aws, x86_64 (Lightsail)
- git 2.43.0

## Swift toolchain

- Swift 6.4.3, official release `swift-6.4.3-RELEASE-ubuntu24.04` (x86_64).
- Source: <https://www.swift.org/download/>; tarball and detached signature
  downloaded from `download.swift.org`.
- Signature: verified with gpg against the Swift.org key bundle
  (<https://swift.org/keys/all-keys.asc>). Result: **Good signature** from
  "Swift 6.x Release Signing Key <swift-infrastructure@forums.swift.org>",
  fingerprint `52BB 7E3D E28A 71BE 22EC 05FF EF80 A866 B47A 981F`.
- Installed non-root under a project-local directory outside this checkout and
  exposed only through a per-process PATH:

```
export PATH=<project-local>/swift-6.4.3-ubuntu24.04/usr/bin:$PATH
```

- No system packages were installed or changed, no host configuration was
  modified, and Docker privileges were not raised for these candidates.

## Portable package manifest

- Package: `Packages/LumaDomain`
- Tools version: `swift-tools-version: 6.3`, deliberately below the pinned 6.4
  toolchain. The GitHub runner's Xcode 26.6 ships Swift 6.3.3, and a 6.4
  manifest stops package resolution before a single line compiles. 6.3 is
  accepted by the 6.4 toolchain here, so the same manifest builds on both.
- Dependencies: none
- Platforms declared: iOS 18 (Technical Requirements proposal, still to be
  validated against the real SDK and device)
- Apple device frameworks (AVFoundation, Core Bluetooth, SwiftUI): not imported
  in `Sources/LumaDomain`; the library target has no imports at all

## Local storage package manifest

- Package: `Packages/LumaStore`
- Tools version: `swift-tools-version: 6.3` (same reason as LumaDomain: the CI
  runner has Swift 6.3.3)
- Dependencies: none outside Foundation and the SQLite3 C API
- Platforms declared: iOS 18
- Targets: `CSQLite` (system library), `LumaStore`, `LumaStoreTests`
- `CSQLite` is a system-library target: `module.modulemap` declares the umbrella
  header `include/CSQLite.h` and `link "sqlite3"`, so Apple platforms link the
  `libsqlite3` that ships with the SDK.
- `Sources/CSQLite/include/sqlite3.h` is the unmodified header from the
  public-domain SQLite 3.45.1 amalgamation
  (`sqlite-amalgamation-3450100.zip`, published by sqlite.org, SHA-256
  `41e066ccd4f89e938f136ceb48c996c54dc381b59fe566dea48864c3750b779e`). It is
  vendored only because Lightsail ships the `libsqlite3.so.0` runtime without
  headers; nothing in the package compiles SQLite from source.

### Linux SQLite linking without root

`ld` needs `libsqlite3.so`, which only `libsqlite3-dev` provides; Lightsail has
`/usr/lib/x86_64-linux-gnu/libsqlite3.so.0` (3.45.1) and the `sqlite3` CLI. No
package was installed. The checks point the linker at a temporary directory that
holds a symlink to the runtime library:

```
link_dir=/tmp/luma-sqlite-link
mkdir -p "$link_dir"
ln -sf /usr/lib/x86_64-linux-gnu/libsqlite3.so.0 "$link_dir/libsqlite3.so"
swift test -Xlinker -L"$link_dir"
```

`-Xlinker -L` is required: `LIBRARY_PATH` alone is ignored by the Swift driver's
own linking step in this toolchain. `scripts/linux-checks.sh` performs this
setup automatically.


## App target configuration (LR-1.3, unchanged in LR-1.4 to LR-2.2)

| Setting | Value | Status |
| --- | --- | --- |
| Target name | `LumaRetailApp` | Proposed, app target only |
| Bundle identifier | `com.lumaretail.local` | Placeholder, local development only |
| Deployment target | iOS 18.0 (`IPHONEOS_DEPLOYMENT_TARGET = 18.0`) | Proposed, pin after device check |
| Swift language version | 5.0 (`SWIFT_VERSION = 5.0`) | Compiles under the Swift 6.4.3 compiler in Swift 5 mode |
| Device family | iPhone only (`TARGETED_DEVICE_FAMILY = 1`) | Portrait first, per UI/UX brief |
| Package link | Local package references `Packages/LumaDomain` and `Packages/LumaStore` | Hand-written project, unverified in Xcode |
| Info.plist | `Config/Info.plist` via `INFOPLIST_FILE` | Parsed and key-checked on Linux |
| Signing | `CODE_SIGN_STYLE = Automatic`, no team committed | Team is chosen on the Mac |

The hand-written `LumaRetail.xcodeproj` has never been opened in Xcode. If it
fails to open or build, `project.yml` regenerates an equivalent project with
XcodeGen. Steps for the Mac are in `XCODE-VERIFICATION.md`.

## Clean-checkout commands

From this repository root, one heavy job at a time:

```
export PATH=<project-local>/swift-6.4.3-ubuntu24.04/usr/bin:$PATH
./scripts/linux-checks.sh
```

The script runs, in order: `swift --version`, `swiftc -parse` for every
`LumaRetailApp` source, then a clean `swift build` and `swift test` for
`Packages/LumaStore`, then the same for `Packages/LumaDomain`. Equivalent manual
commands:

```
cd Packages/LumaStore
rm -rf .build .swiftpm
swift build -Xlinker -L"$link_dir"
swift test  -Xlinker -L"$link_dir"

cd ../LumaDomain
rm -rf .build .swiftpm
swift build
swift test
```

SwiftUI sources cannot be type-checked on Linux. Syntax-check them one at a
time, from the repository root:

```
for f in $(find LumaRetailApp -name '*.swift' | sort); do
  swiftc -parse "$f" || echo "PARSE FAIL $f"
done
```

## Recorded clean runs

### LR-1.2, 30 Nov 2026, commit `88c47b6`

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swift build` | 0 | `Build complete! (6.84 secs)` |
| `swift test` | 0 | `Build complete! (13.34 secs)`, `Executed 2 tests, with 0 failures (0 unexpected)` |

### LR-1.3, 30 Nov 2026, branch `foundation/lr-1-3`

`swiftc -parse` on all nine `LumaRetailApp` sources: exit 0 per file. Then
`rm -rf .build .swiftpm` in `Packages/LumaDomain`, one heavy job at a time.
Timings vary per run; rerun the commands for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swift build` | 0 | `Build complete! (5.29 secs)` |
| `swift test` | 0 | `Build complete! (8.96 secs)`, `Executed 2 tests, with 0 failures (0 unexpected)` |

Xcode build, simulator run and iPhone run are not available on Lightsail and
remain gaps for the device verification step.

### LR-1.4, 30 Nov 2026, branch `foundation/lr-1-4`

Run from a scratch copy of the candidate with no `.git`, `.build` or `.swiftpm`,
using `./scripts/linux-checks.sh` so the SQLite link directory is prepared
automatically. One heavy job at a time. Timings vary per run; rerun the script
for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swiftc -parse` (14 `LumaRetailApp` sources) | 0 | `parse ok` per file, 14 of 14 |
| `LumaStore`: `swift build` | 0 | `Build complete!` |
| `LumaStore`: `swift test` | 0 | `Executed 24 tests, with 0 failures (0 unexpected)` |
| `LumaDomain`: `swift build` | 0 | `Build complete!` |
| `LumaDomain`: `swift test` | 0 | `Executed 2 tests, with 0 failures (0 unexpected)` |
| `scripts/linux-checks.sh` overall | 0 | `all Linux checks passed` |

`LumaStore` test groups: migrations 4, shop repository 11, onboarding draft 6,
concurrency 3. SQLite linked against the runtime `libsqlite3.so.0` 3.45.1
through the temporary symlink described above.

Xcode build, simulator run and iPhone onboarding run remain gaps for the device
verification step; steps are in `XCODE-VERIFICATION.md`.


### LR-2.1, 30 Nov 2026, branch `foundation/lr-2-1`

Run from the working tree first, then repeated from a scratch copy of the
candidate with no `.git`, `.build` or `.swiftpm`, using
`./scripts/linux-checks.sh`. One heavy job at a time. Timings vary per run;
rerun the script for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swiftc -parse` (19 `LumaRetailApp` sources) | 0 | `parse ok` per file, 19 of 19 |
| `LumaStore`: `swift build` | 0 | `Build complete!` |
| `LumaStore`: `swift test` | 0 | `Executed 49 tests, with 0 failures (0 unexpected)` |
| `LumaDomain`: `swift build` | 0 | `Build complete!` |
| `LumaDomain`: `swift test` | 0 | `Executed 2 tests, with 0 failures (0 unexpected)` |
| `scripts/linux-checks.sh` overall | 0 | `all Linux checks passed` |

`LumaStore` test groups: migrations 4, shop repository 11, onboarding draft 6,
concurrency 3, quantity parsing 4, product catalog 19, catalog migration 2.
SQLite linked against the runtime `libsqlite3.so.0` 3.45.1 through the temporary
symlink described above.

Xcode build, SwiftUI type-check, simulator run and the product flow on an iPhone
remain gaps for the device verification step; steps are in
`XCODE-VERIFICATION.md`.

### LR-2.2, 30 Nov 2026, branch `foundation/lr-2-2`

Run from a scratch copy of the candidate with no `.git`, `.build` or `.swiftpm`,
using `./scripts/linux-checks.sh`. One heavy job at a time. Timings vary per
run; rerun the script for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swiftc -parse` (21 `LumaRetailApp` sources) | 0 | `parse ok` per file, 21 of 21 |
| `LumaStore`: `swift build` | 0 | `Build complete!` |
| `LumaStore`: `swift test` | 0 | `Executed 64 tests, with 0 failures (0 unexpected)` |
| `LumaDomain`: `swift build` | 0 | `Build complete!` |
| `LumaDomain`: `swift test` | 0 | `Executed 9 tests, with 0 failures (0 unexpected)` |
| `scripts/linux-checks.sh` overall | 0 | `all Linux checks passed` |

`LumaStore` test groups: migrations 4, shop repository 11, onboarding draft 6,
concurrency 3, quantity parsing 4, product catalog 19, catalog migration 2,
cart 15. `LumaDomain` holds the 2 money tests and 7 cart tests. Xcode build,
SwiftUI type-check, simulator run and the cart flow on an iPhone remain gaps;
steps are in `XCODE-VERIFICATION.md`.

### LR-2.3, 30 Nov 2026, branch `foundation/lr-2-3`

Run from a scratch copy of the candidate with no `.git`, `.build` or `.swiftpm`,
using `./scripts/linux-checks.sh`. One heavy job at a time. Timings vary per
run; rerun the script for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swiftc -parse` (23 `LumaRetailApp` sources) | 0 | `parse ok` per file, 23 of 23 |
| `LumaStore`: `swift build` | 0 | `Build complete!` |
| `LumaStore`: `swift test` | 0 | `Executed 79 tests, with 0 failures (0 unexpected)` |
| `LumaDomain`: `swift build` | 0 | `Build complete!` |
| `LumaDomain`: `swift test` | 0 | `Executed 9 tests, with 0 failures (0 unexpected)` |
| `scripts/linux-checks.sh` overall | 0 | `all Linux checks passed` |

`LumaStore` test groups: migrations 4, shop repository 11, onboarding draft 6,
concurrency 3, quantity parsing 4, product catalog 19, catalog migration 2,
cart 15, checkout 13, catalog reopen 1, extended result code 1. `LumaDomain`
holds the 2 money tests and 7 cart tests. Xcode build, SwiftUI type-check,
simulator run and the payment flow on an iPhone remain gaps; steps are in
`XCODE-VERIFICATION.md`.

### LR-2.4, 1 Dec 2026, branch `foundation/lr-2-4`

Run from a scratch copy of the candidate with no `.git`, `.build` or `.swiftpm`,
using `./scripts/linux-checks.sh`. One heavy job at a time. Timings vary per
run; rerun the script for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swiftc -parse` (26 `LumaRetailApp` sources) | 0 | `parse ok` per file, 26 of 26 |
| `LumaStore`: `swift build` | 0 | `Build complete!` |
| `LumaStore`: `swift test` | 0 | `Executed 88 tests, with 0 failures (0 unexpected)` |
| `LumaDomain`: `swift build` | 0 | `Build complete!` |
| `LumaDomain`: `swift test` | 0 | `Executed 9 tests, with 0 failures (0 unexpected)` |
| `scripts/linux-checks.sh` overall | 0 | `all Linux checks passed` |

`LumaStore` test groups: migrations 4, shop repository 11, onboarding draft 6,
concurrency 3, quantity parsing 4, product catalog 19, catalog migration 2,
cart 15, checkout 13, catalog reopen 1, extended result code 1, receipt 6,
increment lock 3. `LumaDomain` holds the 2 money tests and 7 cart tests. Xcode
build, SwiftUI type-check, simulator run, the receipt on an iPhone and the
negative-money formatter in the app target remain gaps; steps are in
`XCODE-VERIFICATION.md`.

### LR-2.5, 1 Dec 2026, branch `foundation/lr-2-5`

Run from a scratch copy of the candidate made with `git archive`, with no
`.git`, `.build` or `.swiftpm`, using `./scripts/linux-checks.sh`. One heavy job
at a time. Timings vary per run; rerun the script for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swiftc -parse` (30 `LumaRetailApp` sources) | 0 | `parse ok` per file, 30 of 30 |
| `LumaStore`: `swift build` | 0 | `Build complete!` |
| `LumaStore`: `swift test` | 0 | `Executed 99 tests, with 0 failures (0 unexpected)` |
| `LumaDomain`: `swift build` | 0 | `Build complete!` |
| `LumaDomain`: `swift test` | 0 | `Executed 21 tests, with 0 failures (0 unexpected)` |
| `scripts/linux-checks.sh` overall | 0 | `all Linux checks passed` |

`LumaStore` test groups: migrations 4, shop repository 11, onboarding draft 6,
concurrency 3, quantity parsing 4, product catalog 19, catalog migration 2,
cart 15, checkout 13, catalog reopen 1, extended result code 1, receipt 6,
increment lock 3, barcode lookup 8, checkout recovery 3. `LumaDomain` holds the
2 money tests, 7 cart tests, 3 barcode text tests, 6 scan dedupe tests and 3
money text tests. The camera itself is not exercised anywhere on Linux: the
AVFoundation file only passes `swiftc -parse`, and the `#if os(iOS)` branch is
first compiled in Xcode. Steps are in `XCODE-VERIFICATION.md` §11.

### LR-3.1, 1 Dec 2026, branch `foundation/lr-3-1`

Run from a scratch copy of the candidate with no `.git`, `.build` or `.swiftpm`,
using `./scripts/linux-checks.sh`. One heavy job at a time. Timings vary per run;
rerun the script for fresh numbers.

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swiftc -parse` (32 `LumaRetailApp` sources) | 0 | `parse ok` per file, 32 of 32 |
| `LumaStore`: `swift build` | 0 | `Build complete!` |
| `LumaStore`: `swift test` | 0 | `Executed 115 tests, with 0 failures (0 unexpected)` |
| `LumaDomain`: `swift build` | 0 | `Build complete!` |
| `LumaDomain`: `swift test` | 0 | `Executed 50 tests, with 0 failures (0 unexpected)` |
| `scripts/linux-checks.sh` overall | 0 | `all Linux checks passed` |

`LumaStore` test groups: migrations 4, shop repository 11, onboarding draft 6,
concurrency 3, quantity parsing 4, product catalog 19, catalog migration 2,
cart 15, checkout 13, catalog reopen 1, extended result code 1, receipt 6,
increment lock 3, barcode lookup 8, checkout recovery 3, discount and PPN 16.
`LumaDomain` holds 2 money tests, 7 cart tests, 24 discount and PPN tests, 5
percentage text tests, 3 barcode text tests, 6 scan dedupe tests and 3 money
text tests. The 24 discount tests include the story fixture (Rp10.000, 10%,
base Rp9.000, 11% PPN, total Rp9.990), the largest-remainder allocation and the
zero-subtotal case.

The app target is still parsed only: SwiftUI type-checks, the Xcode build, the
simulator and every screen remain device steps in `XCODE-VERIFICATION.md` §12.
