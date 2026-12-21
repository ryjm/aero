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
        .executable(name: "aero-check", targets: ["AeroCheck"]),
    ],
    targets: [
        .target(name: "AeroKit"),
        .target(name: "UrgitKit", dependencies: ["AeroKit"]),
        .executableTarget(name: "AeroCheck", dependencies: ["AeroKit"]),
        .testTarget(name: "AeroKitTests", dependencies: ["AeroKit"]),
        .testTarget(name: "AeroKitLiveTests", dependencies: ["AeroKit"]),
        .testTarget(name: "UrgitKitTests", dependencies: ["UrgitKit", "AeroKit"], resources: [.copy("Fixtures")]),
    ]
)
