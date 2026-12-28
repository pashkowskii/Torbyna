// swift-tools-version: 6.0
import PackageDescription

// Only for the checks: a newer Xcode may have new warnings, and they must not stop those who only build the app.
let settings: [SwiftSetting] =
    Context.environment["TORBYNA_WARNINGS_AS_ERRORS"] == "YES" ? [.unsafeFlags(["-warnings-as-errors"])] : []

let package = Package(
    name: "TorbynaCore",
    platforms: [.macOS("15.4")],
    products: [
        .library(name: "TorbynaCore", targets: ["TorbynaCore"])
    ],
    dependencies: [
        .package(path: "../GRDB.swift")
    ],
    targets: [
        .target(name: "TorbynaCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")], swiftSettings: settings),
        .testTarget(
            name: "TorbynaCoreTests",
            dependencies: ["TorbynaCore", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Samples")],
            swiftSettings: settings
        )
    ]
)
