// swift-tools-version: 5.10
// macos-kit: the shared library of OpenAsy's native macOS apps (SwiftUI + AppKit). Apps build it from source by local
// path (XcodeGen: `packages: OpenAsyMacKit: path: ../macos-kit`); there is no published release.
import PackageDescription

let package = Package(
    name: "OpenAsyMacKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        // Everything in one (`import OpenAsyMacKit` in an app)
        .library(name: "OpenAsyMacKit", targets: ["OpenAsyMacKit"]),
        .library(name: "OpenAsyMacTheme", targets: ["OpenAsyMacTheme"]),
        .library(name: "OpenAsyMacStrings", targets: ["OpenAsyMacStrings"]),
        .library(name: "OpenAsyMacShell", targets: ["OpenAsyMacShell"]),
        .library(name: "OpenAsyMacForms", targets: ["OpenAsyMacForms"]),
        .library(name: "OpenAsyMacGrid", targets: ["OpenAsyMacGrid"]),
        .library(name: "OpenAsyMacCode", targets: ["OpenAsyMacCode"]),
        .library(name: "OpenAsyMacCanvas", targets: ["OpenAsyMacCanvas"]),
        .library(name: "OpenAsyMacNet", targets: ["OpenAsyMacNet"]),
        .library(name: "OpenAsyMacData", targets: ["OpenAsyMacData"]),
        .library(name: "OpenAsyMacDB", targets: ["OpenAsyMacDB"]),
        .library(name: "OpenAsyMacMore", targets: ["OpenAsyMacMore"]),
    ],
    dependencies: [
        // Licences: CodeEditTextView MIT, Citadel MIT (its swift-nio-ssh fork Apache 2.0, BigInt MIT), swift-nio-ssl Apache 2.0
        .package(path: "Vendor/CodeEditTextView"),
        .package(url: "https://github.com/orlandos-nl/Citadel", .upToNextMinor(from: "0.12.1")),
        .package(url: "https://github.com/apple/swift-nio-ssl", from: "2.29.0"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.81.0"),
        // Drivers: changed copies (Vendor/VENDOR.md), MIT
        .package(path: "Vendor/postgres-nio"),
        .package(path: "Vendor/mysql-nio"),
    ],
    targets: [
        .target(name: "OpenAsyMacTheme", resources: [.copy("Resources/Fonts")]),
        .target(name: "OpenAsyMacStrings", resources: [.copy("Resources/Strings")]),
        .target(name: "OpenAsyMacShell", dependencies: ["OpenAsyMacTheme", "OpenAsyMacStrings"]),
        .target(name: "OpenAsyMacForms", dependencies: ["OpenAsyMacTheme", "OpenAsyMacStrings"]),
        .target(name: "OpenAsyMacGrid", dependencies: ["OpenAsyMacTheme", "OpenAsyMacStrings"]),
        .target(name: "OpenAsyMacCode", dependencies: ["OpenAsyMacTheme", .product(name: "CodeEditTextView", package: "CodeEditTextView")]),
        // A general canvas: scrolling, zoom, minimap, selection rectangle, export (the ER diagram of OpenAsy Schema)
        .target(name: "OpenAsyMacCanvas", dependencies: ["OpenAsyMacTheme"]),
        .target(name: "OpenAsyMacNet", dependencies: [
            "OpenAsyMacData",
            .product(name: "Citadel", package: "Citadel"),
            .product(name: "NIOSSL", package: "swift-nio-ssl"),
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
        ]),
        .target(name: "OpenAsyMacData"),
        // Database engines (connections, schema reading, dialect SQL) and the shared connection list (app group):
        // OpenAsy Database Client and OpenAsy Schema
        .target(name: "OpenAsyMacDB", dependencies: [
            "OpenAsyMacNet",
            "OpenAsyMacData",
            .product(name: "PostgresNIO", package: "postgres-nio"),
            .product(name: "MySQLNIO", package: "mysql-nio"),
        ], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "OpenAsyMacMore", dependencies: ["OpenAsyMacTheme", "OpenAsyMacStrings", "OpenAsyMacForms", "OpenAsyMacData"]),
        .target(name: "OpenAsyMacKit", dependencies: [
            "OpenAsyMacTheme", "OpenAsyMacStrings", "OpenAsyMacShell", "OpenAsyMacForms", "OpenAsyMacGrid", "OpenAsyMacCode",
            "OpenAsyMacCanvas", "OpenAsyMacNet", "OpenAsyMacData", "OpenAsyMacMore", "OpenAsyMacDB",
        ]),

        .testTarget(name: "OpenAsyMacThemeTests", dependencies: ["OpenAsyMacTheme"]),
        .testTarget(name: "OpenAsyMacStringsTests", dependencies: ["OpenAsyMacStrings"]),
        .testTarget(name: "OpenAsyMacDataTests", dependencies: ["OpenAsyMacData"]),
        .testTarget(name: "OpenAsyMacNetTests", dependencies: ["OpenAsyMacNet", .product(name: "NIOSSL", package: "swift-nio-ssl")]),
        .testTarget(name: "OpenAsyMacDBTests", dependencies: ["OpenAsyMacDB", "OpenAsyMacNet", "OpenAsyMacData"]),
    ]
)
