// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PaintDropPro",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PaintDropCore",
            targets: ["PaintDropCore"]
        ),
        .library(
            name: "PaintDropRender",
            targets: ["PaintDropRender"]
        ),
        .executable(
            name: "bench",
            targets: ["PaintDropBench"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.19"),
    ],
    targets: [
        .target(
            name: "PaintDropCore",
            dependencies: [
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ]
        ),
        .target(
            name: "PaintDropRender",
            dependencies: ["PaintDropCore"]
        ),
        .executableTarget(
            name: "PaintDropBench",
            dependencies: ["PaintDropCore", "PaintDropRender"]
        ),
        .testTarget(
            name: "PaintDropCoreTests",
            dependencies: ["PaintDropCore"]
        ),
        .testTarget(
            name: "PaintDropRenderTests",
            dependencies: ["PaintDropRender", "PaintDropCore"]
        ),
    ]
)
