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
        .package(path: "../LeoCommon")
    ],
    targets: [
        .binaryTarget(name: "CoolFFmpeg", path: "FFmpeg/CoolFFmpeg.xcframework"),
        .target(
            name: "LeogotoCoolKit",
            dependencies: [
                "CoolFFmpeg",
                .product(name: "LeoCore", package: "LeoCommon")
            ],
            path: "Sources/LeogotoCoolKit",
            resources: [.copy("Resources/FFmpeg-LGPL-2.1.txt")],
            linkerSettings: [
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreServices")
            ]
        ),
        .testTarget(
            name: "LeogotoCoolKitTests",
            dependencies: ["LeogotoCoolKit"],
            path: "Tests/LeogotoCoolKitTests"
        )
    ]
)
