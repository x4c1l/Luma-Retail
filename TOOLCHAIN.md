# Toolchain and portable checks (LR-1.2)

Pinned for the LR-1.2 candidate. Re-check before reuse.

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
  modified, and Docker privileges were not raised for this candidate.

## Manifest

- Package: `Packages/LumaDomain`
- Tools version: `swift-tools-version: 6.4` (matches the pinned toolchain; lower
  it only if the Xcode chosen for LR-1.3 is older)
- Dependencies: none
- Platforms declared: iOS 18 (Technical Requirements proposal, still to be
  validated against the real SDK and device in LR-1.3)
- Apple device frameworks (AVFoundation, Core Bluetooth, SwiftUI): not imported
  in this package

## Clean-checkout commands

From this repository root:

```
export PATH=<project-local>/swift-6.4.3-ubuntu24.04/usr/bin:$PATH
cd Packages/LumaDomain
rm -rf .build .swiftpm
swift build
swift test
```

## Recorded clean run (30 Nov 2026)

| Step | Exit status | Key output |
| --- | --- | --- |
| `swift --version` | 0 | `Swift version 6.4.3 (swift-6.4.3-RELEASE)`, `Target: x86_64-unknown-linux-gnu` |
| `swift build` | 0 | `Build complete! (6.84 secs)` |
| `swift test` | 0 | `Build complete! (13.34 secs)`, `Executed 2 tests, with 0 failures (0 unexpected)` |
