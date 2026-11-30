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
- Tools version: `swift-tools-version: 6.4` (matches the pinned toolchain; lower
  it only if the Xcode chosen for device verification is older)
- Dependencies: none
- Platforms declared: iOS 18 (Technical Requirements proposal, still to be
  validated against the real SDK and device)
- Apple device frameworks (AVFoundation, Core Bluetooth, SwiftUI): not imported
  in `Sources/LumaDomain`; the library target has no imports at all

## App target configuration (LR-1.3)

| Setting | Value | Status |
| --- | --- | --- |
| Target name | `LumaRetailApp` | Proposed, app target only |
| Bundle identifier | `com.lumaretail.local` | Placeholder, local development only |
| Deployment target | iOS 18.0 (`IPHONEOS_DEPLOYMENT_TARGET = 18.0`) | Proposed, pin after device check |
| Swift language version | 5.0 (`SWIFT_VERSION = 5.0`) | Compiles under the Swift 6.4.3 compiler in Swift 5 mode |
| Device family | iPhone only (`TARGETED_DEVICE_FAMILY = 1`) | Portrait first, per UI/UX brief |
| Package link | Local package reference `Packages/LumaDomain`, product `LumaDomain` | Hand-written project, unverified in Xcode |
| Info.plist | `Config/Info.plist` via `INFOPLIST_FILE` | Parsed and key-checked on Linux |
| Signing | `CODE_SIGN_STYLE = Automatic`, no team committed | Team is chosen on the Mac |

The hand-written `LumaRetail.xcodeproj` has never been opened in Xcode. If it
fails to open or build, `project.yml` regenerates an equivalent project with
XcodeGen. Steps for the Mac are in `XCODE-VERIFICATION.md`.

## Clean-checkout commands

From this repository root:

```
export PATH=<project-local>/swift-6.4.3-ubuntu24.04/usr/bin:$PATH
cd Packages/LumaDomain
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
