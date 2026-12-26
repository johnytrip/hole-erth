// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HoleErth",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "HoleErth", path: "Sources/HoleErth")
    ]
)
