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
        .library(name: "UrgitKit", targets: ["UrgitKit"]),
    ],
    targets: [
        .target(name: "AeroKit"),
        .target(name: "UrgitKit", dependencies: ["AeroKit"]),
        .testTarget(name: "AeroKitTests", dependencies: ["AeroKit"]),
        .testTarget(name: "AeroKitLiveTests", dependencies: ["AeroKit"]),
        .testTarget(name: "UrgitKitTests", dependencies: ["UrgitKit", "AeroKit"], resources: [.copy("Fixtures")]),
    ]
)
