// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "silo-swift",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "silo-swift", targets: ["SiloApp"]),
        .library(name: "SiloCore", targets: ["SiloCore"])
    ],
    targets: [
        .target(
            name: "SiloCore",
            path: "Sources/SiloCore"
        ),
        .executableTarget(
            name: "SiloApp",
            dependencies: ["SiloCore"],
            path: "Sources/SiloApp"
        ),
        .testTarget(
            name: "SiloCoreTests",
            dependencies: ["SiloCore"],
            path: "Tests/SiloCoreTests"
        )
    ]
)
