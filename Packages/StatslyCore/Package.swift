// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StatslyCore",
    platforms: [.macOS("15.6")],
    products: [
        .library(name: "StatslyCore", targets: ["StatslyCore"]),
    ],
    targets: [
        .target(name: "StatslyCore"),
        .testTarget(name: "StatslyCoreTests", dependencies: ["StatslyCore"]),
    ]
)
