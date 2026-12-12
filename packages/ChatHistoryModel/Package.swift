// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ChatHistoryModel",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatHistoryModel", targets: ["ChatHistoryModel"]),
    ],
    dependencies: [
        .package(name: "RegramServices", path: "../RegramServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LoomNativeShimmer", path: "../LoomNativeShimmer"),
        .package(name: "InlineStickerLayer", path: "../InlineStickerLayer"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "InlineStickers", path: "../InlineStickers"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "Translate", path: "../Translate"),
        .package(name: "MessageUtils", path: "../MessageUtils"),
        .package(name: "MessageTextUtils", path: "../MessageTextUtils"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "MediaFetchPolicy", path: "../MediaFetchPolicy"),
        .package(name: "MediaSenderTypes", path: "../MediaSenderTypes"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
    ],
    targets: [
        .target(
            name: "ChatHistoryModel",
            dependencies: [
                .product(name: "RegramServices", package: "RegramServices"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomNativeShimmer", package: "LoomNativeShimmer"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "InlineStickers", package: "InlineStickers"),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes", condition: nil),
                .product(name: "Translate", package: "Translate", condition: nil),
                .product(name: "MessageUtils", package: "MessageUtils", condition: nil),
                .product(name: "MessageTextUtils", package: "MessageTextUtils", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "MediaFetchPolicy", package: "MediaFetchPolicy", condition: nil),
                .product(name: "MediaSenderTypes", package: "MediaSenderTypes", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
            ],
            path: "Sources/ChatHistoryModel",
            resources: [.process("Resources")]),
        .testTarget(
            name: "ChatHistoryModelTests",
            dependencies: [
                "ChatHistoryModel",
                .product(name: "RegramServices", package: "RegramServices"),
                .product(name: "MessageUtils", package: "MessageUtils"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ],
            path: "Tests/ChatHistoryModelTests"),
    ]
)
