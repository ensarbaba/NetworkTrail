// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NetworkTrail",
    platforms: [
        .iOS(.v17),
        .macOS("15.0"),
    ],
    products: [
        .library(name: "NetworkTrailSDK", targets: ["NetworkTrailSDK"]),
    ],
    dependencies: [
        .package(url: "https://github.com/kean/Pulse", from: "5.1.0"),
    ],
    targets: [
        .target(
            name: "NetworkTrailSDK",
            dependencies: [
                .product(name: "Pulse", package: "Pulse"),
                .product(name: "PulseProxy", package: "Pulse"),
            ]
        ),
        .testTarget(
            name: "NetworkTrailSDKTests",
            dependencies: [
                "NetworkTrailSDK",
                .product(name: "Pulse", package: "Pulse"),
            ]
        ),
    ]
)
