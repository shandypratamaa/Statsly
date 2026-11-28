// swift-tools-version: 6.0
import PackageDescription

// Thin wrapper around Sparkle so only the app links it (the widget extension doesn't).
let package = Package(
    name: "StatslyUpdater",
    platforms: [.macOS("15.6")],
    products: [
        .library(name: "StatslyUpdater", targets: ["StatslyUpdater"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .target(name: "StatslyUpdater", dependencies: [.product(name: "Sparkle", package: "Sparkle")]),
    ]
)
