// swift-tools-version: 6.3
// LumaStore: local SQLite persistence for Luma Retail V1.
// Uses the SQLite3 C API through a small system library target so the same
// source builds on iOS (Apple SDK libsqlite3) and on Linux (either the distro
// libsqlite3-dev package or the header vendored under Sources/CSQLite/include).
// See README.md in this package for the Linux link step.

import PackageDescription

let package = Package(
    name: "LumaStore",
    platforms: [
        .iOS(.v18),
        .macOS(.v10_15)
    ],
    products: [
        .library(name: "LumaStore", targets: ["LumaStore"])
    ],
    dependencies: [
        .package(path: "../LumaDomain")
    ],
    targets: [
        .systemLibrary(name: "CSQLite", path: "Sources/CSQLite"),
        .target(
            name: "LumaStore",
            dependencies: [
                "CSQLite",
                .product(name: "LumaDomain", package: "LumaDomain")
            ]
        ),
        .testTarget(
            name: "LumaStoreTests",
            dependencies: ["LumaStore", .product(name: "LumaDomain", package: "LumaDomain")]
        )
    ]
)
