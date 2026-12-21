// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeoCommon",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "LeoCore", targets: ["LeoCore"]),
        .library(name: "LeoUI", targets: ["LeoUI"])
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
        .target(
            name: "LeoUI",
            dependencies: ["LeoCore"]
        ),
        .testTarget(
            name: "LeoCoreTests",
            dependencies: ["LeoCore"],
            path: "Tests/LeoCoreTests"
        )
    ]
)
