// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeoAgent",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "LeoAgent", targets: ["LeoAgent"])],
    targets: [
        .target(name: "LeoAgent"),
        .testTarget(name: "LeoAgentTests", dependencies: ["LeoAgent"])
    ]
)
