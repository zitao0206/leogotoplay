// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeogotoCoolKit",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "LeogotoCoolKit", targets: ["LeogotoCoolKit"])
    ],
    dependencies: [
        .package(path: "../LeoCore")
    ],
    targets: [
        .target(
            name: "LeogotoCoolKit",
            dependencies: [
                .product(name: "LeoCore", package: "LeoCore")
            ],
            path: "Sources/LeogotoCoolKit"
        ),
        .testTarget(
            name: "LeogotoCoolKitTests",
            dependencies: ["LeogotoCoolKit"],
            path: "Tests/LeogotoCoolKitTests"
        )
    ]
)
