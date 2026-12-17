// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeoCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "LeoCore", targets: ["LeoCore"])
    ],
    targets: [
        .target(
            name: "LeoCore",
            path: "Sources/LeoCore",
            exclude: [
                "iOS/README.md",
                "macOS/README.md"
            ]
        ),
        .testTarget(
            name: "LeoCoreTests",
            dependencies: ["LeoCore"],
            path: "Tests/LeoCoreTests"
        )
    ]
)
