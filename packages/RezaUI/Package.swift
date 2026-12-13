// swift-tools-version:5.9
import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("PhoneNumberUtils", "../PhoneNumberUtils"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("RezaServices", "../RezaServices"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("InputDataUI", "../InputDataUI"),
    ("LoomPeerImages", "../LoomPeerImages"),
    ("TelegramUtils", "../TelegramUtils"),
    ("AlertsUI", "../AlertsUI"),
]

let package = Package(
    name: "RezaUI",
    defaultLocalization: "en",
    platforms: [.macOS(.v10_15)],
    products: [.library(name: "RezaUI", targets: ["RezaUI"])],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "RezaUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            exclude: ["Loom"],
            resources: [.process("Resources")],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]
        )
    ]
)
