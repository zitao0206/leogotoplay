// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeogotoPlayCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "LeogotoPlayCore", targets: ["LeogotoPlayCore"])
    ],
    targets: [
        .target(
            name: "LeogotoPlayCore",
            path: "Sources/LeogotoPlayCore"
        ),
        .testTarget(
            name: "LeogotoPlayCoreTests",
            dependencies: ["LeogotoPlayCore"],
            path: "Tests/LeogotoPlayCoreTests"
        )
    ]
)
