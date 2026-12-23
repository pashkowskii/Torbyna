// swift-tools-version: 6.0
import PackageDescription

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
        .target(name: "TorbynaCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(
            name: "TorbynaCoreTests",
            dependencies: ["TorbynaCore", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Samples")]
        )
    ]
)
