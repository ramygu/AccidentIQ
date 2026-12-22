// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RoadRiskAtlas",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "RoadRiskAtlas",
            path: "Sources/RoadRiskAtlas"
        ),
        .testTarget(
            name: "RoadRiskAtlasTests",
            dependencies: ["RoadRiskAtlas"]
        )
    ]
)
