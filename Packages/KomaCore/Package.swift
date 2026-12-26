// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KomaCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v14),
    ],
    products: [
        .library(name: "KomaCore", targets: ["KomaCore"]),
    ],
    targets: [
        .target(
            name: "KomaCore",
            path: "Sources/KomaCore"
        ),
        .testTarget(
            name: "KomaCoreTests",
            dependencies: ["KomaCore"],
            path: "Tests/KomaCoreTests"
        ),
    ]
)
