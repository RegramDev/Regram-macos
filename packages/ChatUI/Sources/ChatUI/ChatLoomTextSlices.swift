import Cocoa
import CoreText
import LoomCore
import LoomUI
import TGUIKit

enum ChatLoomTextSlices {
    struct Slice {
        let yOffset: CGFloat
        let layout: LoomHostTextLayout
    }

    static let defaultMaxSliceHeight: CGFloat = 1536
    static let minimumSliceHeight: CGFloat = 256
    private static let maxSidePixels: CGFloat = 6144
    private static let maxAreaPixels: CGFloat = 12 * 1024 * 1024
    private static let outsetWidth: CGFloat = 4
    private static let outsetHeight: CGFloat = 6

    static func maxSliceHeight(width: CGFloat, backingScale: CGFloat = System.backingScale) -> CGFloat {
        let scale = max(3, backingScale.isFinite && backingScale > 0 ? backingScale : 2)
        let clampedWidth = width.isFinite && width > 0 ? width : 1
        let pixelWidth = ceil(clampedWidth * scale) + outsetWidth * scale
        let bySide = floor(maxSidePixels / scale - outsetHeight)
        let byArea = floor((maxAreaPixels / max(1, pixelWidth)) / scale - outsetHeight)
        return max(minimumSliceHeight, min(defaultMaxSliceHeight, bySide, byArea))
    }

    static func slice(
        _ layout: LoomHostTextLayout,
        source: ChatDrawnSelectableText? = nil,
        fold: ChatLoomDrawnTextFold? = nil,
        drawingSize: CGSize? = nil,
        onSpoilerReveal: (() -> Void)? = nil,
        maxHeight: CGFloat? = nil
    ) -> [Slice] {
        let limit = max(minimumSliceHeight, maxHeight ?? maxSliceHeight(width: layout.size.width))
        guard layout.size.height > limit,
              layout.lines.count > 1,
              layout.lines.count == layout.origins.count else {
            return [Slice(yOffset: 0, layout: layout)]
        }

        let painter: ChatLoomDrawnTextPainter?
        if layout.decoration != nil {
            let legacy = (source as? TextViewLayout) ?? (source as? ChatHostSelectableText)?.decorationLayout
            let painterSize = source is ChatHostSelectableText ? legacy?.layoutSize : (drawingSize ?? layout.size)
            guard let legacy,
                  let built = ChatLoomDrawnTextPainter.make(legacy, fold: fold, drawingSize: painterSize ?? layout.size) else {
                return [Slice(yOffset: 0, layout: layout)]
            }
            painter = built
        } else {
            painter = nil
        }

        var vouched = Set<String>()
        for line in layout.lines {
            for run in line.chatGlyphRuns {
                for case let key as String in (CTRunGetAttributes(run) as NSDictionary).allKeys {
                    vouched.insert(key)
                }
            }
        }

        let plainString = NSAttributedString(string: layout.string as String)
        let totalHeight = layout.size.height
        let lines = layout.lines
        let origins = layout.origins

        func cutY(after index: Int, minY: CGFloat) -> CGFloat {
            var prevAscent: CGFloat = 0
            var prevDescent: CGFloat = 0
            _ = CTLineGetTypographicBounds(lines[index], &prevAscent, &prevDescent, nil)
            var nextAscent: CGFloat = 0
            var nextDescent: CGFloat = 0
            _ = CTLineGetTypographicBounds(lines[index + 1], &nextAscent, &nextDescent, nil)
            let prevBottom = origins[index].y + prevDescent
            let nextTop = origins[index + 1].y - nextAscent
            let mid = floor((prevBottom + nextTop) / 2)
            let lower = max(minY + 1, ceil(origins[index].y))
            let upper = max(lower, floor(origins[index + 1].y))
            return min(totalHeight, max(lower, min(upper, mid)))
        }

        var slices: [Slice] = []
        var start = 0
        var sliceTop: CGFloat = 0

        while start < lines.count {
            var end = start + 1
            while end < lines.count {
                let candidateBottom = end + 1 == lines.count ? totalHeight : cutY(after: end, minY: sliceTop)
                if candidateBottom - sliceTop > limit {
                    break
                }
                end += 1
            }

            let isFirst = start == 0
            let isLast = end == lines.count
            let sliceBottom: CGFloat
            if isLast {
                sliceBottom = totalHeight
            } else {
                sliceBottom = max(sliceTop + 1, cutY(after: end - 1, minY: sliceTop))
            }
            let sliceHeight = max(1, sliceBottom - sliceTop)
            let sliceLines = Array(lines[start..<end])
            let sliceOrigins = origins[start..<end].map { CGPoint(x: $0.x, y: $0.y - sliceTop) }

            var minLocation = Int.max
            var maxLocation = 0
            for line in sliceLines {
                let range = CTLineGetStringRange(line)
                if range.location != kCFNotFound {
                    minLocation = min(minLocation, range.location)
                    maxLocation = max(maxLocation, range.location + range.length)
                }
            }
            let charRange = minLocation <= maxLocation
                ? NSRange(location: minLocation, length: maxLocation - minLocation)
                : NSRange(location: 0, length: 0)

            let sliceLinks = layout.links.filter { NSIntersectionRange($0.range, charRange).length > 0 }
            let sliceFills = filterRects(layout.fills, top: sliceTop, bottom: sliceBottom, isFirst: isFirst, isLast: isLast)
            let sliceBackgroundFills = filterRects(layout.backgroundFills, top: sliceTop, bottom: sliceBottom, isFirst: isFirst, isLast: isLast)
            let sliceLineFills: [[(rect: CGRect, color: CGColor)]] = layout.lineFills.isEmpty
                ? []
                : layout.lineFills[start..<end].map { entries in
                    entries.map { ($0.rect.offsetBy(dx: 0, dy: -sliceTop), $0.color) }
                }
            let sliceSpoilers = filterTaggedRects(layout.spoilers, top: sliceTop, bottom: sliceBottom, isFirst: isFirst, isLast: isLast)
            let sliceSpoilerMaskBounds = layout.spoilerMaskBounds.map {
                CGRect(x: $0.minX, y: 0, width: $0.width, height: sliceHeight)
            }
            let sliceEmojis: [(range: NSRange, id: String, rect: CGRect)] = layout.emojis.compactMap { emoji in
                let midY = emoji.rect.midY
                guard (isFirst || midY >= sliceTop) && (isLast || midY < sliceBottom) else { return nil }
                return (emoji.range, emoji.id, emoji.rect.offsetBy(dx: 0, dy: -sliceTop))
            }
            let sliceDecoration = painter?.slicedDecoration(top: sliceTop, height: sliceHeight, isFirst: isFirst, isLast: isLast)

            guard let built = LoomHostTextLayout(
                lines: sliceLines,
                origins: sliceOrigins,
                size: CGSize(width: layout.size.width, height: sliceHeight),
                lineHeight: layout.lineHeight,
                string: plainString,
                paletteIdentity: layout.paletteIdentity,
                supported: layout.supported,
                links: sliceLinks,
                fills: sliceFills,
                backgroundFills: sliceBackgroundFills,
                vouchedKeys: vouched,
                spoilers: sliceSpoilers,
                spoilerColor: layout.spoilerColor,
                emojis: sliceEmojis,
                decoration: sliceDecoration,
                lineFills: sliceLineFills,
                spoilerMaskBounds: sliceSpoilerMaskBounds,
                inlineMediaTint: layout.inlineMediaTint,
                onSpoilerReveal: onSpoilerReveal
            ) else {
                return [Slice(yOffset: 0, layout: layout)]
            }

            slices.append(Slice(yOffset: sliceTop, layout: built))
            start = end
            sliceTop = sliceBottom
        }

        return slices.isEmpty ? [Slice(yOffset: 0, layout: layout)] : slices
    }

    static func slicedFlags(_ base: Value, index: Int, height: CGFloat, count: Int) -> Value {
        guard count > 1, case var .record(fields) = base else { return base }
        if case let .string(block)? = fields["block"] {
            fields["block"] = .string("\(block)#\(index)")
        }
        if case let .string(key)? = fields["k"] {
            fields["k"] = .string("\(key)#\(index)")
        }
        if case let .string(morph)? = fields["mf"] {
            fields["mf"] = .string("\(morph)#\(index)")
        }
        if let existingHeight = fields["h"], existingHeight != .null {
            fields["h"] = ChatLoomDrawnRecord.number(height)
        }
        if let existingRadius = fields["r"], existingRadius != .null {
            fields["r"] = ChatLoomDrawnRecord.number(0)
        }
        return .record(fields)
    }

    private static func filterRects(
        _ items: [(rect: CGRect, color: CGColor)],
        top: CGFloat,
        bottom: CGFloat,
        isFirst: Bool,
        isLast: Bool
    ) -> [(rect: CGRect, color: CGColor)] {
        items.compactMap { item in
            let rect = item.rect
            if rect.height <= 4 {
                let midY = rect.midY
                guard (isFirst || midY >= top) && (isLast || midY < bottom) else { return nil }
                return (rect.offsetBy(dx: 0, dy: -top), item.color)
            }
            let minY = isFirst ? min(top, rect.minY) : top
            let maxY = isLast ? max(bottom, rect.maxY) : bottom
            let clippedTop = max(rect.minY, minY)
            let clippedBottom = min(rect.maxY, maxY)
            guard clippedBottom > clippedTop else { return nil }
            let clipped = CGRect(x: rect.minX, y: clippedTop - top, width: rect.width, height: clippedBottom - clippedTop)
            return (clipped, item.color)
        }
    }

    private static func filterTaggedRects(
        _ items: [(range: NSRange, rect: CGRect)],
        top: CGFloat,
        bottom: CGFloat,
        isFirst: Bool,
        isLast: Bool
    ) -> [(range: NSRange, rect: CGRect)] {
        items.compactMap { item in
            let rect = item.rect
            let minY = isFirst ? min(top, rect.minY) : top
            let maxY = isLast ? max(bottom, rect.maxY) : bottom
            let clippedTop = max(rect.minY, minY)
            let clippedBottom = min(rect.maxY, maxY)
            guard clippedBottom > clippedTop else { return nil }
            let clipped = CGRect(x: rect.minX, y: clippedTop - top, width: rect.width, height: clippedBottom - clippedTop)
            return (item.range, clipped)
        }
    }
}
