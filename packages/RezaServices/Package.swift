// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "RezaServices",
    platforms: [.macOS(.v10_15)],
    products: [.library(name: "RezaServices", targets: ["RezaServices"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore")
    ],
    targets: [
        .target(name: "RezaServices", dependencies: [.product(name: "SharedCore", package: "SharedCore")], resources: [.process("Resources")]),
        .testTarget(name: "RezaServicesTests", dependencies: ["RezaServices", .product(name: "SharedCore", package: "SharedCore")])
    ]
)
