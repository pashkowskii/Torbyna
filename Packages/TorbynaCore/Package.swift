// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TorbynaCore",
    platforms: [.macOS("15.4")],
    products: [
        .library(name: "TorbynaCore", targets: ["TorbynaCore"])
    ],
    targets: [
        .target(name: "TorbynaCore"),
        .testTarget(name: "TorbynaCoreTests", dependencies: ["TorbynaCore"])
    ]
)
