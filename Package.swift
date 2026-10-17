// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AeroKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "AeroKit", targets: ["AeroKit"]),
    ],
    targets: [
        .target(name: "AeroKit"),
        .testTarget(name: "AeroKitTests", dependencies: ["AeroKit"]),
        .testTarget(name: "AeroKitLiveTests", dependencies: ["AeroKit"]),
    ]
)
