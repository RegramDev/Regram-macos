// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "RegramServices",
    platforms: [.macOS(.v10_15)],
    products: [.library(name: "RegramServices", targets: ["RegramServices"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore")
    ],
    targets: [
        .target(name: "RegramServices", dependencies: [.product(name: "SharedCore", package: "SharedCore")], resources: [.process("Resources")]),
        .testTarget(name: "RegramServicesTests", dependencies: ["RegramServices", .product(name: "SharedCore", package: "SharedCore")])
    ]
)
