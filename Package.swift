// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WorldCupLive",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "WorldCupLive",
            path: "Sources/WorldCupLive"
        )
    ]
)
