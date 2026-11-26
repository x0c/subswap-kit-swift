// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SubswapKit",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "SubswapQuotaCore",
            targets: ["SubswapQuotaCore"]
        ),
        .library(
            name: "SubswapQuotaUI",
            targets: ["SubswapQuotaUI"]
        ),
    ],
    targets: [
        .target(
            name: "SubswapQuotaCore",
            resources: [
                .process("Resources"),
            ]
        ),
        .target(
            name: "SubswapQuotaUI",
            dependencies: ["SubswapQuotaCore"],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "SubswapQuotaCoreTests",
            dependencies: ["SubswapQuotaCore", "SubswapQuotaUI"]
        ),
    ]
)
