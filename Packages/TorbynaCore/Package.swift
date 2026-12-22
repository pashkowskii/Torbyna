// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TorbynaCore",
    platforms: [.macOS("15.4")],
    products: [
        .library(name: "TorbynaCore", targets: ["TorbynaCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1")
    ],
    targets: [
        .target(name: "TorbynaCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(
            name: "TorbynaCoreTests",
            dependencies: ["TorbynaCore", .product(name: "GRDB", package: "GRDB.swift")]
        )
    ]
)
