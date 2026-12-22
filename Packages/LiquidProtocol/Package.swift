// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LiquidProtocol",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "LiquidProtocol",
            targets: ["LiquidProtocol"]
        )
    ],
    targets: [
        .target(
            name: "LiquidProtocol"
        ),
        .testTarget(
            name: "LiquidProtocolTests",
            dependencies: ["LiquidProtocol"]
        )
    ]
)
