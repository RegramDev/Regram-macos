import AppKit
import Foundation
import SwiftSignalKit

public enum RegramBranding {
    public static let didChange = Notification.Name("Regram.NativeAppIcon.DidChange")
    static let telegramIconName = "AppIcon"
    public static let defaultIcon = "RGCatFluffyMint"
    public static let icons = [
        defaultIcon,
        "RGCatFluffySky",
        "RGCatFluffyNight",
        "RGCatSitOrange",
        "RGCatSitSilver",
        "RGCatSitBlack",
        "RGCatSitCalico",
        "RGCatSitMidnight",
        "RGCatLoafCalico",
        "RGCatLoafSiamese",
        "RGCatLoafWhite",
        "RGCatLoafOrange",
        "RGCatLoafBlack",
        "RGCatOrange",
        "RGCatCalico",
        "RGCatSiamese",
        "RGCatTuxedo",
        "RGConversation",
        "RGAzure",
        "RGIris",
        "RGMint",
        "RGGathering",
        "RGAmber",
        "RGNebula",
        "RGJade",
        "RGSilver",
        "RGClassic",
        telegramIconName
    ]
    private static let iconKey = "RegramNativeApplicationIcon"
    private static let iconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 4
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private static let renderedCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    public static var selectedIcon: String {
        let value = UserDefaults.standard.string(forKey: iconKey) ?? defaultIcon
        return icons.contains(value) ? value : defaultIcon
    }

    public static var selection: Signal<String, NoError> {
        Signal { subscriber in
            let observer = NotificationCenter.default.addObserver(forName: didChange, object: nil, queue: .main) { _ in subscriber.putNext(selectedIcon) }
            subscriber.putNext(selectedIcon)
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        } |> distinctUntilChanged
    }

    public static func titleKey(_ name: String) -> String {
        let names = [
            defaultIcon: "fluffyGingerMint",
            "RGCatFluffySky": "fluffyGingerSky",
            "RGCatFluffyNight": "fluffyGingerNight",
            "RGCatSitOrange": "sitOrange",
            "RGCatSitSilver": "sitSilver",
            "RGCatSitBlack": "sitBlack",
            "RGCatSitCalico": "sitCalico",
            "RGCatSitMidnight": "sitMidnight",
            "RGCatLoafCalico": "loafCalico",
            "RGCatLoafSiamese": "loafSiamese",
            "RGCatLoafWhite": "loafWhite",
            "RGCatLoafOrange": "loafOrange",
            "RGCatLoafBlack": "loafBlack",
            "RGCatOrange": "orangeTabby",
            "RGCatCalico": "calico",
            "RGCatSiamese": "siamese",
            "RGCatTuxedo": "tuxedo",
            "RGConversation": "conversation",
            "RGAzure": "azure",
            "RGIris": "iris",
            "RGMint": "mint",
            "RGGathering": "gathering",
            "RGAmber": "amber",
            "RGNebula": "nebula",
            "RGJade": "jade",
            "RGClassic": "classic",
            "RGSilver": "silver",
            telegramIconName: "telegram"
        ]
        return "AppIcon.Name." + (names[name] ?? "fluffyGingerMint")
    }

    public static func image(_ name: String, dark: Bool) -> NSImage? {
        guard icons.contains(name) else { return nil }
        if name == telegramIconName {
            return Bundle.main.image(forResource: name)
        }
        let suffix = name == "RGSilver" ? "jpg" : "png"
        let candidates = name == "RGSilver" ? [name] : [name + (dark ? "-dark" : "-light"), name]
        for filename in candidates {
            if let url = Bundle.module.url(forResource: filename, withExtension: suffix, subdirectory: "Branding") ?? Bundle.module.url(forResource: filename, withExtension: suffix) {
                return NSImage(contentsOf: url)
            }
        }
        return nil
    }

    public static func cachedRenderedIcon(_ name: String, dark: Bool, pixelSize: Int) -> CGImage? {
        let key = "\(name):\(dark ? "d" : "l"):\(pixelSize)" as NSString
        return renderedCache.object(forKey: key)
    }

    public static func renderedIcon(_ name: String, dark: Bool, pixelSize: Int) -> CGImage? {
        let key = "\(name):\(dark ? "d" : "l"):\(pixelSize)" as NSString
        if let cached = renderedCache.object(forKey: key) { return cached }
        let rendered: CGImage?
        if name == telegramIconName {
            var rect = CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
            rendered = image(name, dark: dark)?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        } else if let image = image(name, dark: dark), let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            rendered = RegramApplicationIconRenderer.render(source, pixelSize: pixelSize)
        } else {
            rendered = nil
        }
        if let rendered {
            renderedCache.setObject(rendered, forKey: key, cost: max(1, pixelSize * pixelSize * 4))
        }
        return rendered
    }

    public static func applicationIcon(_ name: String, dark: Bool) -> NSImage? {
        if name == telegramIconName {
            return image(name, dark: dark)
        }
        let key = (name + (dark ? ":dark" : ":light")) as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        guard let image = image(name, dark: dark), let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let rendered = RegramApplicationIconRenderer.image(source) else { return nil }
        iconCache.setObject(rendered, forKey: key, cost: 6 * 1024 * 1024)
        return rendered
    }

    public static func effectImage(lightning: Bool) -> NSImage? {
        let name = lightning ? "RGLightning" : "RGSnowflake"
        let ext = lightning ? "pdf" : "png"
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Branding") ?? Bundle.module.url(forResource: name, withExtension: ext) else { return nil }
        return NSImage(contentsOf: url)
    }

    @discardableResult public static func selectIcon(_ name: String, dark: Bool) -> Bool {
        precondition(Thread.isMainThread)
        guard let image = applicationIcon(name, dark: dark) else { return false }
        NSApplication.shared.applicationIconImage = image
        UserDefaults.standard.set(name, forKey: iconKey)
        NotificationCenter.default.post(name: didChange, object: nil)
        return true
    }

    public static func applyCurrentIcon(dark: Bool) {
        precondition(Thread.isMainThread)
        if let image = applicationIcon(selectedIcon, dark: dark) { NSApplication.shared.applicationIconImage = image }
    }
}
