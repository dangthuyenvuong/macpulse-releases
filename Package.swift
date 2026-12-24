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
    ],
    targets: [
        .target(
            name: "MacPulseCore",
            path: "Sources/MacPulseCore"
        ),
        .executableTarget(
            name: "MacPulse",
            dependencies: [
                "MacPulseCore",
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
            dependencies: ["MacPulseCore"],
            path: "Tests/MacPulseCoreTests"
        ),
    ]
)
