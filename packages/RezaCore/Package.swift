// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "RezaCore",
    defaultLocalization: "en",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "RezaCore", targets: ["RezaCore"]),
        .library(name: "RezaSignals", targets: ["RezaSignals"])
    ],
    dependencies: [.package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit")],
    targets: [
        .target(name: "RezaCore", resources: [.process("Resources"), .process("ReSieve/ReSieveModel")]),
        .target(name: "RezaSignals", dependencies: ["RezaCore", .product(name: "SwiftSignalKit", package: "SSignalKit")]),
        .testTarget(name: "RezaCoreTests", dependencies: ["RezaCore", "RezaSignals", .product(name: "SwiftSignalKit", package: "SSignalKit")])
    ]
)
