// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeogotoMemoKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "LeogotoMemoKit", targets: ["LeogotoMemoKit"])],
    dependencies: [.package(path: "../LeoCommon"), .package(path: "../LeoAgent")],
    targets: [
        .target(name: "LeogotoMemoKit", dependencies: [
            .product(name: "LeoCore", package: "LeoCommon"), "LeoAgent"
        ]),
        .testTarget(name: "LeogotoMemoKitTests", dependencies: ["LeogotoMemoKit"])
    ]
)
