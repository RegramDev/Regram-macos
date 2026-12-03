import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import Localization
import TelegramTheme
import TelegramContext
import InputDataUI
import ImageDecodeXPC
import LoomCore
import LoomUI
import LoomTelegram
import RegramCore
import RegramServices

enum WidgetAppIconLoomLibrary {
    static let iconSize = CGSize(width: 60, height: 70)
    static let rowCount = 4

    static func sample(_ icons: [String], random: (Int, Int) -> [Int] = { count, limit in Array(Array(0..<count).shuffled().prefix(limit)) }) -> [String] {
        guard let first = icons.first else { return [] }
        let rest = Array(icons.dropFirst())
        return [first] + random(rest.count, min(7, rest.count)).map { rest[$0] }
    }

    static func record(icons: [String], selected: String, image: (String) -> String) -> Value {
        let languageCode = appCurrentLanguage.primaryLanguage.languageCode
        var list: [Value] = []
        for (i, icon) in icons.enumerated() {
            let name = regramLocalizedString(RegramBranding.titleKey(icon), languageCode: languageCode)
            list.append(.record([
                "id": .string(icon),
                "image": .string(image(icon)),
                "selected": .bool(selected == icon),
                "locked": .bool(false),
                "loading": .bool(false),
                "label": .string(name.isEmpty ? L.appearanceSettings.dockIcon : name),
                "x": .int(20 + (i % rowCount) * Int(iconSize.width)),
                "y": .int(20 + (i / rowCount) * Int(iconSize.height)),
            ]))
        }
        let rows = Int(ceil(CGFloat(icons.count) / CGFloat(rowCount)))
        return .record([
            "icons": .list(list),
            "boxHeight": .int(rows * Int(iconSize.height) + 30),
        ])
    }

    private final class Holder {
        var icons: [String] = RegramBranding.icons
        var shown: [String] = []
        var selected: String = RegramBranding.selectedIcon
        var update: ((Value) -> Void)?
        let state = MetaDisposable()

        deinit {
            state.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, images: WidgetLoomImages) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder()

        func send() {
            holder.update?(record(icons: holder.shown, selected: holder.selected, image: images.dockName))
        }

        func shuffle() {
            holder.shown = sample(holder.icons)
        }

        libraries.implementSource("widgetAppIcon.state") { _, _, update in
            holder.update = update
            holder.state.set((combineLatest(RegramBranding.selection, appearanceSignal) |> deliverOnMainQueue).start(next: { selected, _ in
                holder.selected = selected
                if holder.shown.isEmpty {
                    shuffle()
                }
                send()
            }))
            return {
                holder.update = nil
                holder.state.set(nil)
            }
        }

        libraries.implementAction("widgetAppIcon.shuffle") { _, _ in
            shuffle()
            send()
        }

        libraries.implementAction("widgetAppIcon.select") { args, _ in
            guard let id = args.first?.text, RegramBranding.icons.contains(id) else { return }
            RegramBranding.selectIcon(id, dark: theme.colors.isDark)
        }

        libraries.implementAction("widgetAppIcon.openAppearance") { _, _ in
            AppActions.perform(.widgetOpenAppearance, context)
        }

        return libraries
    }
}

final class WidgetLoomImages: LoomImageSource {
    private static let dockPrefix = "appearance.dock:"
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func dockName(_ id: String) -> String {
        Self.dockPrefix + id + ":" + (theme.colors.isDark ? "d" : "l")
    }

    func handles(_ name: String) -> Bool {
        name == "widget.shuffle" || name.hasPrefix(Self.dockPrefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(Self.dockPrefix) || fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == "widget.shuffle" || name.hasPrefix(Self.dockPrefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "widget.shuffle" {
            update(theme.icons.widget_peers_favorite, false)
            return nil
        }
        guard name.hasPrefix(Self.dockPrefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        let rest = String(name.dropFirst(Self.dockPrefix.count))
        let parts = rest.split(separator: ":", maxSplits: 1)
        let id = String(parts.first ?? "")
        let isDark = parts.count > 1 ? parts[1] == "d" : theme.colors.isDark
        let pixels = Int(ceil(60 * max(scale, 1)))
        update(RegramBranding.renderedIcon(id, dark: isDark, pixelSize: pixels), false)
        return nil
    }
}

func WidgetAppIconController(_ context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let images = WidgetLoomImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let controller = LoomScreens.make(.bundled(id: "widget.appicon", bundle: .module), environment: environment, account: context, libraries: WidgetAppIconLoomLibrary.make(context: context, images: images), images: images)
    controller?.bar = .init(height: 0)
    return controller
}
