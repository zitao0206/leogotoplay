// swift-tools-version:5.9
import Foundation
import PackageDescription

// An offline build may use the same verified release unpacked by scripts/cache_llama.py.
let cached = "Vendor/b13649/llama.xcframework"
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let llama: Target = FileManager.default.fileExists(atPath: root.appendingPathComponent(cached).path)
    ? .binaryTarget(name: "llama", path: cached)
    : .binaryTarget(name: "llama",
        url: "https://github.com/ggml-org/llama.cpp/releases/download/b13649/llama-b13649-xcframework.zip",
        checksum: "3603e53890880f4c8d469b17e5a4a1f7679705087269f0feb672da92b25ac3d0")

let package = Package(
    name: "LeoAgent",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "LeoAgent", targets: ["LeoAgent"])],
    targets: [
        llama,
        .target(name: "LeoAgent", dependencies: [.target(name: "llama", condition: .when(platforms: [.macOS]))],
                resources: [.copy("llama-LICENSE.txt")]),
        .testTarget(name: "LeoAgentTests", dependencies: ["LeoAgent"])
    ]
)
