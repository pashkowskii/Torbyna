// swift-tools-version: 6.1
// GRDB 7.12.1 with SQLCipher instead of the system SQLite.
// The sources are unchanged. Only this file differs from the original, see README.md.

import PackageDescription

let package = Package(
    name: "GRDB.swift",
    platforms: [.macOS(.v10_15)],
    products: [
        .library(name: "GRDB", targets: ["GRDB"])
    ],
    dependencies: [
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift.git", exact: "4.22.0")
    ],
    targets: [
        .target(name: "GRDBSQLCipher", dependencies: [.product(name: "SQLCipher", package: "SQLCipher.swift")]),
        .target(
            name: "GRDB",
            dependencies: [.product(name: "SQLCipher", package: "SQLCipher.swift"), .target(name: "GRDBSQLCipher")],
            path: "GRDB",
            resources: [.copy("PrivacyInfo.xcprivacy")],
            cSettings: [.define("SQLITE_HAS_CODEC")],
            swiftSettings: [
                .define("SQLITE_ENABLE_FTS5"),
                .define("SQLITE_ENABLE_SNAPSHOT"),
                .define("SQLITE_HAS_CODEC"),
                .define("SQLCipher"),
                .enableUpcomingFeature("MemberImportVisibility"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
