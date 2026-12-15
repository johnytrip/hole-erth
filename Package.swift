// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClipDisc",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ClipDisc", path: "Sources/ClipDisc")
    ]
)
