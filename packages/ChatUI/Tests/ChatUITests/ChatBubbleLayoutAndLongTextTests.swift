import AppKit
import ColorPalette
import CoreText
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatBubbleLayoutAndLongTextTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class ScaleWindow: NSWindow {
        var scale: CGFloat = 2
        override var backingScaleFactor: CGFloat { scale }
    }

    private func solidImage(_ gray: CGFloat) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.setFillColor(CGColor(gray: gray, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func drawnDocument() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
        return try Document(data: try LoomScreenBuild.binary(at: file, profile: .telegram))
    }

    private func makeDrawnLoomView(
        document: Document,
        scope: ChatLoomDrawnRows,
        rowHeight: CGFloat,
        viewportSize: CGSize = CGSize(width: 420, height: 600),
        scale: CGFloat = 2,
        candidate: @escaping (Int) -> ChatLoomDrawnRows.Candidate
    ) throws -> (view: LoomView, window: ScaleWindow) {
        var loomTheme = LoomTheme.dark
        loomTheme.images = { [weak images = scope.images] name in images?.image(name) }
        var context = LoomUIContext(theme: loomTheme, localize: { $0 })
        context.libraries = context.libraries.merged(with: scope.libraries())
        let frame = CGRect(origin: .zero, size: viewportSize)
        let view = LoomView(
            document: document,
            context: context,
            initialState: ["rows": .list([])],
            frame: frame,
            trust: .app,
            startsSources: false,
            rendersInitially: false,
            hostTextRegistry: scope.registry
        )
        view.runtime.rowHeightHint = { _, item in ChatLoomHistoryList.drawnHintHeight(item) }
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let palette = loomTheme.identity
        XCTAssertTrue(view.bindLazyRowResources(to: list, prepare: { lifetime, value in
            guard let row = ChatLoomHistoryList.drawnRow(value) else { return }
            scope.begin(lifetime, key: row.key, revision: row.revision, palette: palette, candidate: candidate(row.key))
        }, retire: { scope.end($0) }))
        view.startSources()
        let window = ScaleWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.scale = scale
        view.adoptBacking(of: window)
        window.contentView = view
        let rows: Value = .list([
            .record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [
                .double(Double(rowHeight)), .int(0), .int(1), .int(1), .null
            ]))
        ])
        view.runtime.set("rows", rows)
        view.updateNow()
        CATransaction.flush()
        return (view, window)
    }

    private func renderedTextPixelCount(
        in element: Element,
        stripY: CGFloat,
        stripHeight: CGFloat,
        stripWidth: CGFloat,
        scale: CGFloat
    ) throws -> (nonTransparent: Int, textLayerCount: Int, maxPixelHeight: CGFloat) {
        let rootLayer = try XCTUnwrap(element.renderObject as? CALayer)
        var textLayers: [CALayer] = []
        element.forEachDescendant { child in
            guard child.kind == .text, let layer = child.renderObject as? CALayer else { return }
            textLayers.append(layer)
        }
        let maxPixelHeight = textLayers.map { $0.bounds.height * $0.contentsScale }.max() ?? 0
        let pixelWidth = max(1, Int(ceil(stripWidth * scale)))
        let pixelHeight = max(1, Int(ceil(stripHeight * scale)))
        let rgba = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgba,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: 0, y: -stripY)
        let stripRect = CGRect(x: 0, y: stripY, width: stripWidth, height: stripHeight)
        for layer in textLayers {
            let rect = rootLayer.convert(layer.bounds, from: layer)
            guard rect.intersects(stripRect) else { continue }
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            layer.render(in: context)
            context.restoreGState()
        }
        let image = try XCTUnwrap(context.makeImage())
        let rep = NSBitmapImageRep(cgImage: image)
        var nonTransparent = 0
        var y = 0
        while y < rep.pixelsHigh {
            var x = 0
            while x < rep.pixelsWide {
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.05 {
                    nonTransparent += 1
                }
                x += 2
            }
            y += 2
        }
        return (nonTransparent, textLayers.count, maxPixelHeight)
    }

    private func longChineseAttributedText(repeats: Int = 260) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let bodyFont = NSFont.systemFont(ofSize: 13)
        for index in 0 ..< repeats {
            result.append(NSAttributedString(
                string: "第\(index + 1)段：这是一段用于测试超长消息文本渲染的中文内容，包含换行与链接 ",
                attributes: [.font: bodyFont, .foregroundColor: NSColor.white]
            ))
            if index % 20 == 0 {
                result.append(NSAttributedString(
                    string: "https://example.com/\(index)",
                    attributes: [.font: bodyFont, .foregroundColor: NSColor.blue, .link: "https://example.com/\(index)"]
                ))
            }
            result.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont, .foregroundColor: NSColor.white]))
        }
        return result
    }

    private func longChineseRichCaptionAttributedText(repeats: Int = 260) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let bodyFont = NSFont.systemFont(ofSize: 13)
        let quoteColors = PeerNameColors.Colors(main: NSColor.blue, secondary: nil, tertiary: nil)
        let quoteData = TextViewBlockQuoteData(id: 1, colors: quoteColors, space: 4)
        let codeData = TextViewBlockQuoteData(id: 2, colors: quoteColors, isCode: true, space: 4)
        let quoteStart = repeats / 2 - 4
        let quoteEnd = repeats / 2 + 4
        let codeStart = repeats / 4
        let codeEnd = repeats / 4 + 3
        for index in 0 ..< repeats {
            let lineStart = result.length
            result.append(NSAttributedString(
                string: "第\(index + 1)段：这是一段用于测试超长富文本消息渲染的中文内容，包含普通段落、引用块与链接 ",
                attributes: [.font: bodyFont, .foregroundColor: NSColor.white]
            ))
            if index % 15 == 0 {
                result.append(NSAttributedString(
                    string: "https://example.com/post/\(index)",
                    attributes: [.font: bodyFont, .foregroundColor: NSColor.blue, .link: "https://example.com/post/\(index)"]
                ))
            }
            result.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont, .foregroundColor: NSColor.white]))
            let lineRange = NSRange(location: lineStart, length: result.length - lineStart)
            if index >= quoteStart && index < quoteEnd {
                result.addAttribute(TextInputAttributes.quote, value: quoteData, range: lineRange)
            } else if index >= codeStart && index < codeEnd {
                result.addAttribute(TextInputAttributes.quote, value: codeData, range: lineRange)
            }
        }
        return result
    }

    func testMediaGeometryWidensBubbleForLongStatusLineWithCaption() throws {
        let captionString = NSAttributedString(
            string: "https://raw.githubusercontent.com/Tag36/Surge/refs/heads/main/unicom.sgmodule",
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white]
        )
        let captionHost = try XCTUnwrap(ChatCompactTextLayout.body(captionString, maxWidth: 190))
        var chrome = ChatCompactCardGeometry.Chrome.none
        chrome.rightLead = 95
        chrome.centeredThread = true

        for incoming in [true, false] {
            let geometry = ChatCompactMediaGeometry(
                width: 600,
                size: CGSize(width: 217, height: 300),
                incoming: incoming,
                hasBubble: true,
                blockWidth: 450,
                date: CGSize(width: 165, height: 12),
                state: nil,
                read: nil,
                caption: .host(captionHost),
                chrome: chrome
            )
            let leadingPadding = ChatCompactRowGeometry.bubbleInset + (incoming ? ChatCompactRowGeometry.additionInset : 0)
            let trailingPadding = ChatCompactRowGeometry.bubbleInset + (incoming ? 0 : ChatCompactRowGeometry.additionInset)
            XCTAssertGreaterThanOrEqual(geometry.stamp.minX, geometry.bubble.minX + leadingPadding - 0.5)
            XCTAssertLessThanOrEqual(geometry.stamp.maxX, geometry.bubble.maxX - trailingPadding + 0.5)
        }
    }

    func testMediaGeometryWidensBubbleForLongOverlayStatusLine() {
        var chrome = ChatCompactCardGeometry.Chrome.none
        chrome.rightLead = 95
        let geometry = ChatCompactMediaGeometry(
            width: 600,
            size: CGSize(width: 150, height: 300),
            incoming: true,
            hasBubble: true,
            blockWidth: 450,
            date: CGSize(width: 165, height: 12),
            state: nil,
            read: nil,
            caption: nil,
            chrome: chrome
        )
        XCTAssertGreaterThanOrEqual(geometry.bubble.width, ChatCompactMediaGeometry.minimumBubbleWidth(stampWidth: geometry.stamp.width, overlay: true))
        XCTAssertGreaterThanOrEqual(geometry.stamp.minX, geometry.bubble.minX + ChatCompactRowGeometry.additionInset)
    }

    func testAudioGeometryWidensBubbleForLongStatusLine() {
        var chrome = ChatCompactCardGeometry.Chrome.none
        chrome.rightLead = 95
        let geometry = ChatCompactMediaGeometry(
            audioWidth: 600,
            contentSize: CGSize(width: 160, height: 40),
            incoming: true,
            round: false,
            canTranscribe: false,
            dateBelow: true,
            date: CGSize(width: 165, height: 12),
            state: nil,
            read: nil,
            chrome: chrome
        )
        let leadingPadding = ChatCompactRowGeometry.bubbleInset + ChatCompactRowGeometry.additionInset
        XCTAssertGreaterThanOrEqual(geometry.stamp.minX, geometry.bubble.minX + leadingPadding - 0.5)
    }

    func testRowGeometryWidensBubbleForLongStatusLineWithoutAdditionalLine() {
        var chrome = ChatCompactCardGeometry.Chrome.none
        chrome.rightLead = 95
        let input = ChatCompactRowGeometry.Input(
            rowWidth: 600,
            isIncoming: true,
            sideButtons: 1,
            text: .init(size: CGSize(width: 140, height: 40), lastLine: nil, forcesLine: false),
            right: .init(date: CGSize(width: 165, height: 12)),
            chrome: chrome
        )
        let geometry = ChatCompactRowGeometry(input)
        let leadingPadding = ChatCompactRowGeometry.bubbleInset + ChatCompactRowGeometry.additionInset
        XCTAssertGreaterThanOrEqual(geometry.stampFrame.minX, geometry.bubbleFrame.minX + leadingPadding - 0.5)
    }

    func testLongTextSlicingKeepsEveryTileWithinLoomBitmapLimits() throws {
        let attributed = longChineseAttributedText(repeats: 260)
        let decorations = ChatCompactTextLayout.Decorations(
            strokeLinks: true,
            isDomainLink: { _, _ in true },
            vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]),
            highlight: nil
        )
        let baseLayout = try XCTUnwrap(ChatCompactTextLayout.body(attributed, maxWidth: 300, decorations: decorations))
        XCTAssertGreaterThan(baseLayout.size.height, 4096)

        let slices = ChatLoomTextSlices.slice(baseLayout)
        XCTAssertGreaterThan(slices.count, 1)

        var lineCursor = 0
        for slice in slices {
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: slice.layout.size.width + 4, height: slice.layout.size.height + 6, scale: 2))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: slice.layout.size.width + 4, height: slice.layout.size.height + 6, scale: 3))
            XCTAssertEqual(slice.layout.lines.count, slice.layout.origins.count)
            for (index, origin) in slice.layout.origins.enumerated() {
                let original = baseLayout.origins[lineCursor + index]
                XCTAssertEqual(slice.yOffset + origin.y, original.y, accuracy: 0.001)
                XCTAssertEqual(origin.x, original.x, accuracy: 0.001)
            }
            lineCursor += slice.layout.lines.count
        }
        XCTAssertEqual(lineCursor, baseLayout.lines.count)
    }

    func testTextBubbleAndVisualBubbleAdmitLongTextAsMultiplePartsPreservingMarkupIndices() throws {
        let attributed = longChineseAttributedText(repeats: 260)
        let decorations = ChatCompactTextLayout.Decorations(
            strokeLinks: true,
            isDomainLink: { _, _ in true },
            vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]),
            highlight: nil
        )
        let baseLayout = try XCTUnwrap(ChatCompactTextLayout.body(attributed, maxWidth: 300, decorations: decorations))
        let selectable = ChatHostSelectableText(host: baseLayout, string: attributed, interactions: TextViewInteractions())
        let buttonString = NSAttributedString(string: "Open", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
        let buttonHost = try XCTUnwrap(ChatCompactTextLayout.body(buttonString, maxWidth: 100))
        let buttonText = ChatHostSelectableText(host: buttonHost, string: buttonString, interactions: TextViewInteractions(), mayItems: false)
        let fill = try solidImage(0.2)
        let mask = try solidImage(0.5)
        let backdrop = ChatLoomBubbleBackdrop(
            frame: CGRect(x: 0, y: 0, width: 340, height: baseLayout.size.height + 40),
            fill: fill,
            mask: mask,
            slice: "12 12 12 12",
            assetScale: 2
        )

        var textBubble = ChatLoomTextBubble(
            backdrop: backdrop,
            body: .init(selectable, drawingSize: baseLayout.size, origin: CGPoint(x: 16, y: 10)),
            time: nil,
            edit: nil,
            state: nil,
            read: nil
        )
        textBubble.families = [.links, .entities]
        textBubble.extras.parts.append(.init(suffix: "~mk0_0", text: .init(buttonText, drawingSize: buttonHost.size, origin: CGPoint(x: 20, y: baseLayout.size.height + 20))))

        let textScope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 128, costLimit: 4 << 20, imageLimit: 16, measures: true))
        let textToken = NSObject()
        textScope.begin(textToken, key: 1, revision: 1, palette: 0, candidate: .bubble(textBubble))
        let textRegistered = try XCTUnwrap(textScope.registration(for: 1))
        XCTAssertGreaterThan(textRegistered.registrations.count, 2)
        for registration in textRegistered.registrations {
            let layout = try XCTUnwrap(textScope.registry.layout(registration.id))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: layout.size.width + 4, height: layout.size.height + 6, scale: 2))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: layout.size.width + 4, height: layout.size.height + 6, scale: 3))
        }
        if case let .record(fields) = textRegistered.value,
           case let .list(parts)? = fields["parts"],
           case let .list(x5t)? = fields["x5t"] {
            XCTAssertGreaterThan(parts.count, 0)
            XCTAssertEqual(x5t.count, 1)
        } else {
            XCTFail("expected sliced parts and preserved x5t list")
        }
        textScope.end(textToken)

        var visualBubble = ChatLoomVisualBubble(kind: .single, backdrop: backdrop, bubbleFrame: backdrop.frame)
        visualBubble.families = [.visual, .links, .entities]
        visualBubble.extras.parts.append(.init(suffix: "t", text: .init(selectable, drawingSize: baseLayout.size, origin: CGPoint(x: 16, y: 120))))
        visualBubble.extras.parts.append(.init(suffix: "~mk0_0", text: .init(buttonText, drawingSize: buttonHost.size, origin: CGPoint(x: 20, y: baseLayout.size.height + 140))))
        visualBubble.extras.rich.append(ChatLoomDrawnElement.rect("mk0_0", CGRect(x: 10, y: baseLayout.size.height + 130, width: 100, height: 32), color: .gray, radius: 6))

        let visualScope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 128, costLimit: 4 << 20, imageLimit: 16, measures: true))
        let visualToken = NSObject()
        visualScope.begin(visualToken, key: 2, revision: 1, palette: 0, candidate: .visual(visualBubble))
        let visualRegistered = try XCTUnwrap(visualScope.registration(for: 2))
        XCTAssertGreaterThan(visualRegistered.registrations.count, 2)
        for registration in visualRegistered.registrations {
            let layout = try XCTUnwrap(visualScope.registry.layout(registration.id))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: layout.size.width + 4, height: layout.size.height + 6, scale: 2))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: layout.size.width + 4, height: layout.size.height + 6, scale: 3))
        }
        if case let .record(fields) = visualRegistered.value,
           case let .list(parts)? = fields["parts"],
           case let .list(mkt)? = fields["mkt"] {
            XCTAssertGreaterThan(parts.count, 1)
            XCTAssertEqual(mkt.count, 2)
        } else {
            XCTFail("expected sliced visual caption parts and preserved mkt list")
        }
        visualScope.end(visualToken)

        let quoteData = TextViewBlockQuoteData(id: 1, colors: PeerNameColors.Colors(main: .blue, secondary: nil, tertiary: nil), space: 4)
        let quotedString = NSMutableAttributedString(attributedString: attributed)
        quotedString.addAttribute(TextInputAttributes.quote, value: quoteData, range: NSRange(location: 0, length: quotedString.length))
        let quotedLayout = TextViewLayout(quotedString, alwaysStaticItems: true)
        quotedLayout.measure(width: 300)
        XCTAssertGreaterThan(quotedLayout.layoutSize.height, 4096)
        let quotedHost = try XCTUnwrap(ChatLoomTextBubble.hostLayout(quotedLayout, drawingSize: quotedLayout.layoutSize, paletteIdentity: 0, families: [.links, .entities, .richText]))
        XCTAssertNotNil(quotedHost.decoration)
        let quotedSlices = ChatLoomTextSlices.slice(quotedHost, source: quotedLayout, drawingSize: quotedLayout.layoutSize)
        XCTAssertGreaterThan(quotedSlices.count, 1)
        for slice in quotedSlices {
            XCTAssertNotNil(slice.layout.decoration)
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: slice.layout.size.width + 4, height: slice.layout.size.height + 6, scale: 2))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: slice.layout.size.width + 4, height: slice.layout.size.height + 6, scale: 3))
        }
    }

    func testLongRichCaptionInVisualBubbleRendersNonBlankPixelsAcrossTopMiddleAndBottomInLoomView() throws {
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        System.updateScaleFactor(2)

        let attributed = longChineseRichCaptionAttributedText(repeats: 260)
        let richBody = try XCTUnwrap(ChatCompactRichBody(
            attributed,
            width: 310,
            selectText: NSColor.blue.withAlphaComponent(0.35),
            strokeLinks: true,
            mayItems: true,
            spoilerColor: NSColor.gray,
            spoilerRevealed: false
        ))
        XCTAssertGreaterThan(richBody.host.size.height, 4096)
        XCTAssertNotNil(richBody.host.decoration)

        let missingDecorationSelectable = ChatHostSelectableText(
            host: richBody.host,
            string: attributed,
            interactions: TextViewInteractions(),
            mayItems: true,
            alwaysStaticItems: true
        )
        let unsliced = ChatLoomTextSlices.slice(richBody.host, source: missingDecorationSelectable, drawingSize: richBody.host.size)
        XCTAssertEqual(unsliced.count, 1)

        let captionOrigin = CGPoint(x: 20, y: 190)
        let captionHeight = richBody.host.size.height
        let rowHeight = captionOrigin.y + captionHeight + 30
        let fill = try solidImage(0.18)
        let mask = try solidImage(1.0)
        let backdrop = ChatLoomBubbleBackdrop(
            frame: CGRect(x: 10, y: 2, width: 340, height: rowHeight - 4),
            fill: fill,
            mask: mask,
            slice: "slice 1 1 1 1",
            assetScale: 2
        )
        let document = try drawnDocument()

        var unslicedVisualBubble = ChatLoomVisualBubble(kind: .single, backdrop: backdrop, bubbleFrame: backdrop.frame)
        unslicedVisualBubble.families = [.visual, .links, .entities, .richText]
        unslicedVisualBubble.extras.parts.append(.init(suffix: "t", text: .init(missingDecorationSelectable, drawingSize: richBody.host.size, origin: captionOrigin)))
        let unslicedScope = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(entryLimit: 128, costLimit: 4 << 20, imageLimit: 16, measures: true))
        let (unslicedView, unslicedWindow) = try makeDrawnLoomView(document: document, scope: unslicedScope, rowHeight: rowHeight, scale: 2) { _ in
            .visual(unslicedVisualBubble)
        }
        defer { unslicedWindow.close() }
        let unslicedElement = try XCTUnwrap(unslicedView.element(id: "m1"))
        let unslicedTop = try renderedTextPixelCount(in: unslicedElement, stripY: captionOrigin.y + 4, stripHeight: 140, stripWidth: 360, scale: 2)
        XCTAssertEqual(unslicedTop.textLayerCount, 1)
        XCTAssertEqual(unslicedTop.nonTransparent, 0)

        let selectable = ChatHostSelectableText(
            host: richBody.host,
            string: attributed,
            interactions: TextViewInteractions(),
            mayItems: true,
            alwaysStaticItems: true,
            decorationLayout: richBody.layout
        )

        var visualBubble = ChatLoomVisualBubble(kind: .single, backdrop: backdrop, bubbleFrame: backdrop.frame)
        visualBubble.families = [.visual, .links, .entities, .richText]
        visualBubble.extras.parts.append(.init(suffix: "t", text: .init(selectable, drawingSize: richBody.host.size, origin: captionOrigin)))

        let scope = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(entryLimit: 128, costLimit: 4 << 20, imageLimit: 16, measures: true))
        let (view, window) = try makeDrawnLoomView(document: document, scope: scope, rowHeight: rowHeight, scale: 2) { _ in
            .visual(visualBubble)
        }
        defer { window.close() }

        let registered = try XCTUnwrap(scope.registration(for: 1))
        XCTAssertGreaterThan(registered.registrations.count, 2)
        let element = try XCTUnwrap(view.element(id: "m1"))

        let topBand = try renderedTextPixelCount(in: element, stripY: captionOrigin.y + 4, stripHeight: 140, stripWidth: 360, scale: 2)
        let middleBand = try renderedTextPixelCount(in: element, stripY: captionOrigin.y + captionHeight / 2 - 70, stripHeight: 140, stripWidth: 360, scale: 2)
        let bottomBand = try renderedTextPixelCount(in: element, stripY: captionOrigin.y + captionHeight - 144, stripHeight: 140, stripWidth: 360, scale: 2)

        XCTAssertGreaterThan(topBand.textLayerCount, 2)
        XCTAssertLessThanOrEqual(topBand.maxPixelHeight, CGFloat(LoomRuntimeLimits.bitmapSide))
        XCTAssertGreaterThan(topBand.nonTransparent, 200)
        XCTAssertGreaterThan(middleBand.nonTransparent, 200)
        XCTAssertGreaterThan(bottomBand.nonTransparent, 200)
    }

    func testLongPlainCaptionAndRichTextBubbleRenderNonBlankPixelsAcrossTopMiddleAndBottomInLoomView() throws {
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        System.updateScaleFactor(2)

        let document = try drawnDocument()
        let fill = try solidImage(0.18)
        let mask = try solidImage(1.0)

        let plainText = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: 13)
        for index in 0 ..< 260 {
            plainText.append(NSAttributedString(
                string: "第\(index + 1)行：这是一段纯文本超长说明文字，用来验证单色 LiveTextLayer 切片渲染在顶部、中部、底部全部正常显示。\n",
                attributes: [.font: font, .foregroundColor: NSColor.white]
            ))
        }
        let plainHost = try XCTUnwrap(ChatCompactTextLayout.body(plainText, maxWidth: 310))
        XCTAssertGreaterThan(plainHost.size.height, 4096)
        let plainSelectable = ChatHostSelectableText(host: plainHost, string: plainText, interactions: TextViewInteractions())
        let plainOrigin = CGPoint(x: 20, y: 190)
        let plainRowHeight = plainOrigin.y + plainHost.size.height + 30
        let plainBackdrop = ChatLoomBubbleBackdrop(
            frame: CGRect(x: 10, y: 2, width: 340, height: plainRowHeight - 4),
            fill: fill,
            mask: mask,
            slice: "slice 1 1 1 1",
            assetScale: 2
        )
        var plainVisual = ChatLoomVisualBubble(kind: .single, backdrop: plainBackdrop, bubbleFrame: plainBackdrop.frame)
        plainVisual.families = [.visual]
        plainVisual.extras.parts.append(.init(suffix: "t", text: .init(plainSelectable, drawingSize: plainHost.size, origin: plainOrigin)))

        let plainScope = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(entryLimit: 128, costLimit: 4 << 20, imageLimit: 16, measures: true))
        let (plainView, plainWindow) = try makeDrawnLoomView(document: document, scope: plainScope, rowHeight: plainRowHeight, scale: 2) { _ in
            .visual(plainVisual)
        }
        defer { plainWindow.close() }
        let plainElement = try XCTUnwrap(plainView.element(id: "m1"))
        let plainTop = try renderedTextPixelCount(in: plainElement, stripY: plainOrigin.y + 4, stripHeight: 140, stripWidth: 360, scale: 2)
        let plainMid = try renderedTextPixelCount(in: plainElement, stripY: plainOrigin.y + plainHost.size.height / 2 - 70, stripHeight: 140, stripWidth: 360, scale: 2)
        let plainBottom = try renderedTextPixelCount(in: plainElement, stripY: plainOrigin.y + plainHost.size.height - 144, stripHeight: 140, stripWidth: 360, scale: 2)
        XCTAssertGreaterThan(plainTop.textLayerCount, 2)
        XCTAssertLessThanOrEqual(plainTop.maxPixelHeight, CGFloat(LoomRuntimeLimits.bitmapSide))
        XCTAssertGreaterThan(plainTop.nonTransparent, 200)
        XCTAssertGreaterThan(plainMid.nonTransparent, 200)
        XCTAssertGreaterThan(plainBottom.nonTransparent, 200)

        let richAttributed = longChineseRichCaptionAttributedText(repeats: 260)
        let richBody = try XCTUnwrap(ChatCompactRichBody(
            richAttributed,
            width: 310,
            selectText: NSColor.blue.withAlphaComponent(0.35),
            strokeLinks: true,
            mayItems: true,
            spoilerColor: NSColor.gray,
            spoilerRevealed: false
        ))
        let richSelectable = ChatHostSelectableText(
            host: richBody.host,
            string: richAttributed,
            interactions: TextViewInteractions(),
            mayItems: true,
            alwaysStaticItems: true,
            decorationLayout: richBody.layout
        )
        let textOrigin = CGPoint(x: 20, y: 12)
        let textRowHeight = textOrigin.y + richBody.host.size.height + 30
        let textBackdrop = ChatLoomBubbleBackdrop(
            frame: CGRect(x: 10, y: 2, width: 340, height: textRowHeight - 4),
            fill: fill,
            mask: mask,
            slice: "slice 1 1 1 1",
            assetScale: 2
        )
        var textBubble = ChatLoomTextBubble(
            backdrop: textBackdrop,
            body: .init(richSelectable, drawingSize: richBody.host.size, origin: textOrigin),
            time: nil,
            edit: nil,
            state: nil,
            read: nil
        )
        textBubble.families = [.links, .entities, .richText]

        let textScope = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(entryLimit: 128, costLimit: 4 << 20, imageLimit: 16, measures: true))
        let (textView, textWindow) = try makeDrawnLoomView(document: document, scope: textScope, rowHeight: textRowHeight, scale: 2) { _ in
            .bubble(textBubble)
        }
        defer { textWindow.close() }
        let textElement = try XCTUnwrap(textView.element(id: "m1"))
        let textTop = try renderedTextPixelCount(in: textElement, stripY: textOrigin.y + 4, stripHeight: 140, stripWidth: 360, scale: 2)
        let textMid = try renderedTextPixelCount(in: textElement, stripY: textOrigin.y + richBody.host.size.height / 2 - 70, stripHeight: 140, stripWidth: 360, scale: 2)
        let textBottom = try renderedTextPixelCount(in: textElement, stripY: textOrigin.y + richBody.host.size.height - 144, stripHeight: 140, stripWidth: 360, scale: 2)
        XCTAssertGreaterThan(textTop.textLayerCount, 2)
        XCTAssertLessThanOrEqual(textTop.maxPixelHeight, CGFloat(LoomRuntimeLimits.bitmapSide))
        XCTAssertGreaterThan(textTop.nonTransparent, 200)
        XCTAssertGreaterThan(textMid.nonTransparent, 200)
        XCTAssertGreaterThan(textBottom.nonTransparent, 200)
    }

    func testChromeAndCardAdmitSliceTallTextWithinLoomBitmapLimits() throws {
        let attributed = longChineseAttributedText(repeats: 260)
        let layout = TextViewLayout(attributed, alwaysStaticItems: true)
        layout.measure(width: 300)
        XCTAssertGreaterThan(layout.layoutSize.height, 4096)

        var chrome = ChatLoomDrawnRowChrome()
        chrome.families = [.links, .entities]
        chrome.parts.append(.init(suffix: "wpt", text: .init(layout, drawingSize: layout.layoutSize, origin: CGPoint(x: 16, y: 12))))
        let registry = LoomHostText(limit: 128, costLimit: 4 << 20, keepsTextForRegistration: true)
        let images = ChatLoomBubbleImages(limit: 16)
        let admittedChrome = try XCTUnwrap(chrome.admit(key: 1, prefix: "chrome", palette: 0, registry: registry, images: images))
        XCTAssertGreaterThan(admittedChrome.registrations.count, 2)
        for registration in admittedChrome.registrations {
            let sliceLayout = try XCTUnwrap(registry.layout(registration.id))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: sliceLayout.size.width + 4, height: sliceLayout.size.height + 6, scale: 2))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: sliceLayout.size.width + 4, height: sliceLayout.size.height + 6, scale: 3))
        }
        if case let .record(fields) = admittedChrome.value, case let .list(parts)? = fields["parts"] {
            XCTAssertEqual(parts.count, admittedChrome.registrations.count)
        } else {
            XCTFail("expected sliced chrome parts")
        }

        let owner = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 128, costLimit: 4 << 20, imageLimit: 16, measures: true))
        var card = ChatLoomDrawnCard(kind: .gift, families: [.links, .entities, .serviceCards])
        card.open("g0", frame: CGRect(x: 0, y: 0, width: 340, height: layout.layoutSize.height + 20))
        card.add(.text(layout, CGPoint(x: 16, y: 10)))
        let cardToken = NSObject()
        owner.begin(cardToken, key: 3, revision: 1, palette: 0, candidate: .card(card))
        let registeredCard = try XCTUnwrap(owner.registration(for: 3))
        XCTAssertGreaterThan(registeredCard.registrations.count, 2)
        for registration in registeredCard.registrations {
            let sliceLayout = try XCTUnwrap(owner.registry.layout(registration.id))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: sliceLayout.size.width + 4, height: sliceLayout.size.height + 6, scale: 2))
            XCTAssertNotNil(LoomRuntimeLimits.bitmap(width: sliceLayout.size.width + 4, height: sliceLayout.size.height + 6, scale: 3))
        }
        owner.end(cardToken)
    }
}
