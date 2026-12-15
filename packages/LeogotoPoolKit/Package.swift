// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeogotoPoolKit",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "LeogotoPoolKit", targets: ["LeogotoPoolKit"])
    ],
    dependencies: [
        .package(path: "../LeoCore")
    ],
    targets: [
        .target(
            name: "LeogotoPoolKit",
            dependencies: [
                .product(name: "LeoCore", package: "LeoCore")
            ],
            path: "Sources/LeogotoPoolKit"
        ),
        .testTarget(
            name: "LeogotoPoolKitTests",
            dependencies: ["LeogotoPoolKit"],
            path: "Tests/LeogotoPoolKitTests"
        )
    ]
)
