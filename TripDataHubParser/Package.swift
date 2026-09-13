// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "TripDataHubParser",
    platforms: [
        .iOS("18.0"),
        .macOS(.v13)
    ],
    products: [
        .library(name: "TripDataHubParser", targets: ["TripDataHubParser"])
    ],
    targets: [
        .target(name: "TripDataHubParser"),
        .testTarget(
            name: "TripDataHubParserTests",
            dependencies: ["TripDataHubParser"],
            resources: [.copy("Resources")]
        )
    ]
)
