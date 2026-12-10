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
    ],
    targets: [
        .target(
            name: "PaintDropCore"
        ),
        .target(
            name: "PaintDropRender",
            dependencies: ["PaintDropCore"]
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
