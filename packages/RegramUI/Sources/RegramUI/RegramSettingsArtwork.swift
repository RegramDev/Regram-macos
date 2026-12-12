import Cocoa
import TGUIKit
import RegramCore
import RegramServices
import TelegramTheme

public enum RegramSettingsArtwork {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 64
        return cache
    }()

    public static func entry(dark: Bool) -> CGImage? {
        let icon = RegramBranding.selectedIcon
        return cached("entry-\(icon)-\(dark)") {
            guard let image = RegramBranding.image(icon, dark: dark) ?? resource("regram-" + (dark ? "dark" : "light"), extension: "png") else { return nil }
            return generateImage(CGSize(width: 24, height: 24), contextGenerator: { size, context in
                let bounds = CGRect(origin: .zero, size: size)
                context.clear(bounds)
                context.addPath(CGPath(roundedRect: bounds, cornerWidth: 5, cornerHeight: 5, transform: nil))
                context.clip()
                context.interpolationQuality = .high
                context.draw(image.precomposed(), in: bounds)
            })
        }
    }

    static func category(_ category: RegramCategory) -> CGImage? {
        let symbol: String
        let top: UInt32
        let bottom: UInt32
        switch category {
        case .messages:
            symbol = "bubble.left.and.bubble.right.fill"
            top = 0x2F9BFF
            bottom = 0x007AFF
        case .input:
            symbol = "keyboard.fill"
            top = 0x7A78F0
            bottom = 0x5856D6
        case .translation:
            symbol = "character.bubble.fill"
            top = 0xC66EF2
            bottom = 0x9B3FD6
        case .privacy:
            symbol = "hand.raised.fill"
            top = 0xFFAC33
            bottom = 0xF57C00
        case .media:
            symbol = "photo.on.rectangle.angled"
            top = 0xFF5C7A
            bottom = 0xE62E5C
        case .appearance:
            symbol = "paintbrush.fill"
            top = 0x45C7DC
            bottom = 0x1E9BB8
        case .network:
            symbol = "network"
            top = 0x4CD964
            bottom = 0x28B44B
        case .tools:
            symbol = "wrench.and.screwdriver.fill"
            top = 0x8E8E93
            bottom = 0x636366
        case .notifications:
            symbol = "bell.badge.fill"
            top = 0xFF5E57
            bottom = 0xE0312B
        }
        return badgeImage(symbol, top: top, bottom: bottom)
    }

    static func symbolImage(_ name: String) -> CGImage? {
        if name == "sparkles" {
            return badgeImage(name, top: 0xFFB833, bottom: 0xF08700)
        }
        return cached("symbol-tile-\(name)-\(theme.colors.accent.hexString)") {
            guard #available(macOS 11.0, *), let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) else { return nil }
            let glyph = image.precomposed(theme.colors.accent)
            let glyphSize = glyph.backingSize.aspectFitted(NSSize(width: 16, height: 16))
            return generateImage(NSSize(width: 24, height: 24), contextGenerator: { size, context in
                let bounds = CGRect(origin: .zero, size: size)
                context.clear(bounds)
                context.setFillColor(theme.colors.accent.withAlphaComponent(0.14).cgColor)
                context.addPath(CGPath(roundedRect: bounds, cornerWidth: 6.5, cornerHeight: 6.5, transform: nil))
                context.fillPath()
                context.draw(glyph, in: CGRect(x: (size.width - glyphSize.width) / 2, y: (size.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height))
            })
        }
    }

    private static func badgeImage(_ name: String, top: UInt32, bottom: UInt32) -> CGImage? {
        cached("badge-\(name)-\(top)-\(bottom)") {
            let glyph: CGImage?
            if #available(macOS 11.0, *), let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13.5, weight: .semibold)) {
                glyph = image.precomposed(.white)
            } else {
                glyph = nil
            }
            let glyphSize = glyph?.backingSize.aspectFitted(NSSize(width: 15, height: 15)) ?? .zero
            let colors = [NSColor(rgb: top).cgColor, NSColor(rgb: bottom).cgColor] as CFArray
            return generateImage(NSSize(width: 24, height: 24), contextGenerator: { size, context in
                let bounds = CGRect(origin: .zero, size: size)
                context.clear(bounds)
                context.addPath(CGPath(roundedRect: bounds, cornerWidth: 6.5, cornerHeight: 6.5, transform: nil))
                context.clip()
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: 0, y: 0), options: [])
                } else {
                    context.setFillColor(NSColor(rgb: bottom).cgColor)
                    context.fill(bounds)
                }
                if let glyph {
                    context.draw(glyph, in: CGRect(x: (size.width - glyphSize.width) / 2, y: (size.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height))
                }
            })
        }
    }

    private static func resource(_ name: String, extension suffix: String) -> NSImage? {
        Bundle.module.url(forResource: name, withExtension: suffix).flatMap(NSImage.init(contentsOf:))
    }

    private static func cached(_ key: String, make: () -> CGImage?) -> CGImage? {
        let key = "\(key)-\(System.backingScale)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let image = make() else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
