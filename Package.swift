// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MacCommander",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MacCommander", path: "Sources/MacCommander")
    ]
)
