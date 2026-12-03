// swift-tools-version:5.9
import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("AvatarUI", "../AvatarUI"),
    ("PhoneNumberUtils", "../PhoneNumberUtils"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("RegramServices", "../RegramServices"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramUtils", "../TelegramUtils"),
    ("AlertsUI", "../AlertsUI")
]

let package = Package(
    name: "RegramUI",
    defaultLocalization: "en",
    platforms: [.macOS(.v10_15)],
    products: [.library(name: "RegramUI", targets: ["RegramUI"])],
    dependencies: deps.map { .package(name: $0.0, path: $0.1) },
    targets: [.target(name: "RegramUI", dependencies: [
    ] + deps.map { .product(name: $0.0, package: $0.0) }, resources: [.process("Resources")])]
)
