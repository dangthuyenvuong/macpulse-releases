// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacPulse",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacPulse", targets: ["MacPulse"]),
        .library(name: "MacPulseCore", targets: ["MacPulseCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", .upToNextMinor(from: "1.99.6")),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.11.1"),
        .package(url: "https://github.com/vapor/postgres-nio.git", from: "1.21.0"),
        // These already come with PostgresNIO; named because the driver imports them.
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.27.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.60.0"),
    ],
    targets: [
        .target(
            name: "MacPulseCore",
            path: "Sources/MacPulseCore"
        ),
        // Database drivers, kept apart so the terminal host does not link them.
        .target(
            name: "MacPulseDatabase",
            dependencies: [
                "MacPulseCore",
                .product(name: "PostgresNIO", package: "postgres-nio"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ],
            path: "Sources/MacPulseDatabase"
        ),
        .executableTarget(
            name: "MacPulse",
            dependencies: [
                "MacPulseCore",
                "MacPulseDatabase",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/MacPulse",
            // The bundle keeps Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // Runs the Projects shells, so they outlive the app.
        .executableTarget(
            name: "MacPulseTerminalHost",
            dependencies: ["MacPulseCore"],
            path: "Sources/MacPulseTerminalHost"
        ),
        .testTarget(
            name: "MacPulseCoreTests",
            dependencies: ["MacPulseCore", "MacPulseDatabase"],
            path: "Tests/MacPulseCoreTests"
        ),
    ]
)
