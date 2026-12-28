// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MiniCpp",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MiniCpp"),
        .testTarget(name: "MiniCppTests", dependencies: ["MiniCpp"])
    ]
)
