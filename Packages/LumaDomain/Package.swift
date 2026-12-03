// swift-tools-version: 6.3
// LumaDomain: portable business domain for Luma Retail V1.
// No Apple device frameworks (AVFoundation, Core Bluetooth, SwiftUI) are imported here.
// Keep this package buildable and testable on Linux (see TOOLCHAIN.md at the repo root).

import PackageDescription

let package = Package(
    name: "LumaDomain",
    platforms: [
        .iOS(.v18),
        .macOS(.v10_15)
    ],
    products: [
        .library(name: "LumaDomain", targets: ["LumaDomain"])
    ],
    targets: [
        .target(name: "LumaDomain"),
        .testTarget(name: "LumaDomainTests", dependencies: ["LumaDomain"])
    ]
)
