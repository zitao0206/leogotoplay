// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeogotoDropKit",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "LeogotoDropKit", targets: ["LeogotoDropKit"])
    ],
    dependencies: [
        .package(path: "../LeoCommon")
    ],
    targets: [
        .target(
            name: "LeogotoDropKit",
            dependencies: [
                .product(name: "LeoCore", package: "LeoCommon")
            ],
            path: "Sources/LeogotoDropKit"
        ),
        .testTarget(
            name: "LeogotoDropKitTests",
            dependencies: ["LeogotoDropKit"],
            path: "Tests/LeogotoDropKitTests"
        )
    ]
)
