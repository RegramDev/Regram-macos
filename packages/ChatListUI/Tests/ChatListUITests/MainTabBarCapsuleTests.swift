import XCTest
import SwiftSignalKit
import TGUIKit
import LocalAnimations
import LottiePlayer
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI
import InputDataUI
@testable import ChatListUI

final class MainTabBarCapsuleTests: XCTestCase {
    private let legacyBehaviors = [
        "Reordering keeps the selected tab selected without switching pages (no didChangedIndex) and saves the order once (didReorderTabs)",
        "After a reorder every tab keeps its own hover handlers (the settings prewarm follows the settings tab)",
        "Right click on a tab runs that tab's long-hover handler with the in-window anchor control at its position",
        "A second click on the selected tab scrolls the page up",
        "Selecting a tab goes through MainTabContainerHost and drives the mounted page",
        "Animated tabs keep their Lottie sticker; plain tabs keep their normal and selected images",
        "Badges: the AI assistant count caps at 99+ on red with white text; no badge at zero",
        "The capsule sits 20 pt from the sides, 16 pt from the bottom, 48 pt tall and at most 500 wide; content is inset 64 pt",
        "A customized main.tabbar that hides a tab still opens, moves and anchors the clicked tab, because it names tabs by key",
    ]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class Page: ViewController {
        var scrollups = 0

        override func scrollup(force: Bool = false) {
            scrollups += 1
        }
    }

    private func image() -> CGImage {
        generateImage(NSMakeSize(24, 24), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
        })!
    }

    private func makeTabs(_ titles: [String], longHover: ((String, Control) -> Void)? = nil) -> (MainTabContainerHost, [Page], [TabItem]) {
        let host = MainTabContainerHost()
        host.bar = .init(height: 0)
        host._frameRect = NSRect(x: 0, y: 0, width: 400, height: 700)
        host.loadViewIfNeeded()
        var pages: [Page] = []
        let items = titles.map { title -> TabItem in
            let page = Page()
            page.bar = .init(height: 0)
            pages.append(page)
            let item = TabItem(image: image(), selectedImage: image(), controller: page, longHoverHandler: longHover.map { handler in { control in handler(title, control) } })
            item.accessibilityTitle = title
            host.add(tab: item)
            return item
        }
        host.allowsTabReordering = true
        host.view.layoutSubtreeIfNeeded()
        return (host, pages, items)
    }

    func testAReorderKeepsTheSelectedTabWithoutSwitchingPages() {
        let (host, pages, items) = makeTabs(["A", "B", "C", "D"])
        host.select(index: 1)
        var changes: [Int] = []
        host.didChangedIndex = { changes.append($0) }
        var saves = 0
        host.didReorderTabs = { saves += 1 }
        host.moveTab(from: 0, to: 2)
        XCTAssertEqual((0 ..< host.count).map { host.tab(at: $0).accessibilityTitle }, ["B", "C", "A", "D"])
        XCTAssertTrue(host.tab(at: host.selectedTabIndex) === items[1])
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(host.selectedTabIndex, 0)
        XCTAssertEqual(changes, [])
        XCTAssertEqual(saves, 1)
        host.moveTab(from: 3, to: 0)
        XCTAssertEqual((0 ..< host.count).map { host.tab(at: $0).accessibilityTitle }, ["D", "B", "C", "A"])
        XCTAssertTrue(host.tab(at: host.selectedTabIndex) === items[1])
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(saves, 2)
    }

    func testHoverHandlersFollowTheirTabAfterAReorder() {
        let (host, _, _) = makeTabs(["A", "B", "C"])
        var hovered: [String] = []
        host.control(for: 2).set(handler: { _ in hovered.append("C+") }, for: .Hover)
        host.control(for: 2).set(handler: { _ in hovered.append("C-") }, for: .Normal)
        host.moveTab(from: 2, to: 0)
        host.hoverTab(at: 1, hovering: true)
        host.hoverTab(at: 1, hovering: false)
        XCTAssertEqual(hovered, [])
        host.hoverTab(at: 0, hovering: true)
        host.hoverTab(at: 0, hovering: false)
        XCTAssertEqual(hovered, ["C+", "C-"])
    }

    func testRightClickRunsTheTabsLongHoverHandlerWithItsAnchor() {
        var opened: [(String, Control)] = []
        let (host, _, _) = makeTabs(["A", "B"], longHover: { title, control in opened.append((title, control)) })
        host.longHoverTab(at: 1)
        XCTAssertEqual(opened.map(\.0), ["B"])
        XCTAssertTrue(opened.first?.1 === host.control(for: 1))
        XCTAssertTrue(host.anchorControl(for: 1) === host.control(for: 1))
        host.longHoverTab(at: 5)
        XCTAssertEqual(opened.count, 1)
    }

    func testRepeatAndSelectGoThroughTheContainer() {
        let (host, pages, _) = makeTabs(["A", "B", "C"])
        host.select(index: 0)
        var changes: [Int] = []
        host.didChangedIndex = { changes.append($0) }
        let model = MainTabBarModel(container: host, context: nil, menus: nil)
        model.event("repeatTab", [.int(0)])
        XCTAssertEqual(pages[0].scrollups, 1, legacyBehaviors[3])
        model.select(2)
        XCTAssertEqual(changes, [2], legacyBehaviors[4])
        XCTAssertEqual(host.selectedTabIndex, 2, legacyBehaviors[4])
        XCTAssertTrue(host.current === pages[2], legacyBehaviors[4])
        model.select(9)
        XCTAssertEqual(changes, [2], legacyBehaviors[4])
    }

    func testTheInstalledCapsuleDrivesTheTabContainerHost() throws {
        let (host, pages, _) = makeTabs(["A", "B", "C"])
        let environment = LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        guard let chrome = makeMainTabBarChrome(container: host, context: nil, environment: environment, menus: nil) else {
            throw XCTSkip("main.tabbar did not load")
        }
        host.surface.install(chrome)
        host.updateFrame(NSRect(x: 0, y: 0, width: 400, height: 700), transition: .immediate)
        host.select(index: 2)
        XCTAssertTrue(host.current === pages[2], legacyBehaviors[4])
        XCTAssertEqual(host.selectedTabIndex, 2, legacyBehaviors[4])
        host.select(index: 0)
        XCTAssertTrue(host.current === pages[0], legacyBehaviors[4])
    }

    func testRecordsCarryAssetsTitlesAndUnreadCounts() {
        let (host, _, items) = makeTabs(["Assistant"])
        let animated = TabAnimatedItem(.tab_calls, image: image(), selectedImage: image(), controller: ViewController())
        animated.accessibilityTitle = "Calls"
        host.add(tab: animated)
        let menus = MainTabBarMenus()
        let model = MainTabBarModel(container: host, context: nil, menus: menus)
        let count = ValuePromise<Int>(150, ignoreRepeated: true)
        menus.setBadgeCount(count.get(), for: items[0].controller)
        let exp = expectation(description: "badge")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1)
        let records = model.records()
        XCTAssertEqual(records.count, 2)
        func field(_ value: Value, _ key: String) -> Value? {
            guard case let .record(record) = value else { return nil }
            return record[key]
        }
        XCTAssertEqual(field(records[0], "title"), .string("Assistant"))
        XCTAssertNotEqual(field(records[0], "image"), field(records[0], "selectedImage"))
        XCTAssertEqual(field(records[0], "unreadCount"), .int(150))
        XCTAssertEqual(field(records[0], "globalBadge"), .bool(false))
        XCTAssertEqual(field(records[1], "lottie")?.asString?.hasSuffix(LocalAnimatedSticker.tab_calls.rawValue), true)
        XCTAssertEqual(field(records[1], "unreadCount"), .int(0))
        XCTAssertNotEqual(field(records[0], "key"), field(records[1], "key"))
        count.set(0)
        let cleared = expectation(description: "cleared")
        DispatchQueue.main.async { cleared.fulfill() }
        wait(for: [cleared], timeout: 1)
        XCTAssertEqual(field(model.records()[0], "unreadCount"), .int(0))
    }

    func testScaleChangesRealignExistingCapsuleAndMenuAnchors() throws {
        final class ScaleWindow: NSWindow {
            var scale: CGFloat = 1
            override var backingScaleFactor: CGFloat { scale }
        }

        let size = NSSize(width: 380, height: 700)
        let frame = NSRect(origin: .zero, size: size)
        let (host, pages, _) = makeTabs(["Contacts", "Calls", "Settings"])
        let environment = LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let chrome = try XCTUnwrap(makeMainTabBarChrome(container: host, context: nil, environment: environment, menus: nil))
        let window = ScaleWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = host.view
        host.surface.install(chrome)
        host.updateFrame(frame, transition: .immediate)
        host.select(index: 1)
        let loomView = try XCTUnwrap(chrome.screen.loomView)

        for reorder in [false, true] {
            host.allowsTabReordering = reorder
            for scale: CGFloat in [1, 2, 1] {
                window.scale = scale
                chrome.view.viewDidChangeBackingProperties()
                loomView.viewDidChangeBackingProperties()
                let refreshed = expectation(description: "backing geometry at \(scale)×")
                DispatchQueue.main.async { refreshed.fulfill() }
                wait(for: [refreshed], timeout: 1)
                loomView.updateNow()

                let expected = MainTabBarGeometry.itemFrames(in: size, count: 3, reorder: reorder, scale: scale)
                XCTAssertEqual(loomView.runtime.value(of: "scale"), .double(Double(scale)))
                XCTAssertEqual((0..<3).map { host.anchorControl(for: $0).frame }, expected)
                for index in 0..<3 {
                    let key = MainTabBarModel.key(host.tab(at: index))
                    let item = try XCTUnwrap(loomView.element(id: "tabs.item." + key))
                    XCTAssertEqual(loomView.rect(of: item), expected[index])
                }
                XCTAssertTrue(host.current === pages[1])
                XCTAssertEqual(host.selectedTabIndex, 1)
            }
        }
    }

    func testTheCapsuleGeometryMatchesTheLegacyLayout() {
        XCTAssertEqual(MainTabBarGeometry.capsule(in: NSMakeSize(380, 700), scale: 2), NSMakeRect(20, 636, 340, 48))
        XCTAssertEqual(MainTabBarGeometry.capsule(in: NSMakeSize(801, 700), scale: 2), NSMakeRect(150.5, 636, 500, 48))
        XCTAssertEqual(MainTabBarGeometry.contentBottomInset, 64)
        let frames = MainTabBarGeometry.itemFrames(in: NSMakeSize(380, 700), count: 3, reorder: false, scale: 2)
        XCTAssertEqual(frames.map(\.minX), [24, 134.5, 245])
        XCTAssertEqual(frames.map(\.width), [110.5, 110.5, 111])
        XCTAssertEqual(frames.first?.minY, 640)
        XCTAssertEqual(frames.first?.height, 40)
        XCTAssertEqual(MainTabBarGeometry.itemFrames(in: NSMakeSize(380, 700), count: 3, reorder: true, scale: 2).map(\.width), [110.5, 110.5, 110.5])
    }

    private func screenHidingContacts() throws -> LoomScreenSource {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let bundled = try String(contentsOf: root.appendingPathComponent("Sources/ChatListUI/Loom/main.tabbar.loom"), encoding: .utf8)
        let shown = "func shownTabs(items) = items"
        XCTAssertTrue(bundled.contains(shown))
        let compile = LoomCompilation.compile
        LoomCompilation.compile = { source, prelude, libraries, trust in
            (try Document(data: LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: trust).encoded()), [:])
        }
        addTeardownBlock { LoomCompilation.compile = compile }
        return .screen(id: "main.tabbar", bundled: bundled.replacingOccurrences(of: shown, with: "func shownTabs(items) = filter(items, tab => tab.id != \"contacts\")"))
    }

    func testClickingEachTabOfADocumentThatHidesContactsOpensThatTab() throws {
        var opened: [(String, Control)] = []
        let titles = ["Contacts", "Calls", "Chats", "Settings"]
        let (host, pages, _) = makeTabs(titles, longHover: { title, control in opened.append((title, control)) })
        host.identifyTab = { page in pages.firstIndex { $0 === page }.map { titles[$0].lowercased() } }
        let size = NSSize(width: 380, height: 700)
        let frame = NSRect(origin: .zero, size: size)
        let environment = LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let chrome = try XCTUnwrap(makeMainTabBarChrome(container: host, context: nil, environment: environment, menus: nil, source: try screenHidingContacts()))
        let lensEnabled = LoomTabGroup.lensEnabled
        let eventTime = LoomTabGroup.eventTime
        var clock: TimeInterval = 100
        LoomTabGroup.lensEnabled = { false }
        LoomTabGroup.eventTime = { clock }
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer {
            LoomTabGroup.lensEnabled = lensEnabled
            LoomTabGroup.eventTime = eventTime
            window.contentView = nil
            window.close()
        }
        window.contentView = host.view
        host.surface.install(chrome)
        host.updateFrame(frame, transition: .immediate)
        host.select(index: 2)
        let loomView = try XCTUnwrap(chrome.screen.loomView)
        func settle() {
            let turn = expectation(description: "main queue")
            DispatchQueue.main.async { turn.fulfill() }
            wait(for: [turn], timeout: 1)
            loomView.updateNow()
        }
        func key(_ title: String) -> String {
            MainTabBarModel.key(host.tab(at: (0 ..< host.count).first { host.tab(at: $0).accessibilityTitle == title }!))
        }
        func item(_ title: String) throws -> Element {
            try XCTUnwrap(loomView.element(id: "tabs.item." + key(title)), title)
        }
        func click(_ title: String) throws {
            let rect = loomView.rect(of: try item(title))
            let point = loomView.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: clock, windowNumber: window.windowNumber,
                                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                type == .leftMouseDown ? loomView.mouseDown(with: event) : loomView.mouseUp(with: event)
                clock += 0.05
            }
            settle()
        }
        settle()
        XCTAssertNil(loomView.element(id: "tabs.item." + key("Contacts")), legacyBehaviors[8])
        let shownFrames = try ["Calls", "Chats", "Settings"].map { loomView.rect(of: try item($0)) }
        XCTAssertEqual(shownFrames, MainTabBarGeometry.itemFrames(in: size, count: 3, reorder: true, scale: window.backingScaleFactor), legacyBehaviors[8])

        for title in ["Calls", "Settings", "Chats", "Calls", "Settings"] {
            try click(title)
            let index = try XCTUnwrap(titles.firstIndex(of: title))
            XCTAssertTrue(host.current === pages[index], "\(title) \(legacyBehaviors[8])")
            XCTAssertEqual(host.tab(at: host.selectedTabIndex).accessibilityTitle, title, legacyBehaviors[8])
        }
        try click("Settings")
        XCTAssertEqual(pages[3].scrollups, 1, legacyBehaviors[3])

        host.select(index: 0)
        settle()
        XCTAssertTrue(host.current === pages[0], legacyBehaviors[8])
        try click("Calls")
        XCTAssertTrue(host.current === pages[1], legacyBehaviors[8])

        XCTAssertTrue(chrome.screen.handle("tabReorder", [.int(2), .int(0)]))
        settle()
        XCTAssertEqual((0 ..< host.count).map { host.tab(at: $0).accessibilityTitle }, ["Contacts", "Settings", "Calls", "Chats"], legacyBehaviors[8])
        XCTAssertTrue(host.current === pages[1])
        for title in ["Settings", "Chats", "Calls"] {
            try click(title)
            XCTAssertTrue(host.current === pages[titles.firstIndex(of: title)!], "\(title) after reorder")
        }

        chrome.model.event("longHoverTab", [.string(key("Chats"))])
        XCTAssertEqual(opened.map(\.0), ["Chats"], legacyBehaviors[2])
        let anchor = try XCTUnwrap(opened.first?.1)
        XCTAssertEqual(anchor.superview?.convert(anchor.frame, to: loomView), loomView.rect(of: try item("Chats")), legacyBehaviors[2])
    }

    private func solidIcon() -> CGImage {
        generateImage(NSMakeSize(48, 32), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.setFillColor(NSColor(srgbRed: 0.62, green: 0.62, blue: 0.62, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 12, y: 4, width: 24, height: 24))
        })!
    }

    private func cgImage(from contents: Any?) -> CGImage? {
        guard let contents else { return nil }
        let ref = contents as CFTypeRef
        guard CFGetTypeID(ref) == CGImage.typeID else { return nil }
        return (ref as! CGImage)
    }

    private func centerPixelRGBA(_ image: CGImage) -> (r: Int, g: Int, b: Int, a: Int) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return (0, 0, 0, 0) }
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (0, 0, 0, 0)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let offset = ((height / 2) * width + (width / 2)) * 4
        return (Int(data[offset]), Int(data[offset + 1]), Int(data[offset + 2]), Int(data[offset + 3]))
    }

    private func assertRGBA(_ actual: (r: Int, g: Int, b: Int, a: Int), _ expected: (r: Int, g: Int, b: Int, a: Int), tolerance: Int = 2, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(actual.r - expected.r), tolerance, "r=\(actual.r) expected \(expected.r)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(actual.g - expected.g), tolerance, "g=\(actual.g) expected \(expected.g)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(actual.b - expected.b), tolerance, "b=\(actual.b) expected \(expected.b)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(actual.a - expected.a), tolerance, "a=\(actual.a) expected \(expected.a)", file: file, line: line)
    }

    private func mediaLayer(for tab: TabItem, in loomView: LoomView) -> LoomLayer? {
        guard let item = loomView.element(id: "tabs.item." + MainTabBarModel.key(tab)) else { return nil }
        var found: Element?
        item.forEachDescendant { element in
            if found == nil, element.kind == .media { found = element }
        }
        return found?.renderObject as? LoomLayer
    }

    private func verifyAnimatedTabFallback(renderer: ((Data, NSColor?, Int32?) -> LottieRendererBridge?)?) throws {
        let previousRenderer = makeLottieRenderer
        makeLottieRenderer = renderer
        defer { makeLottieRenderer = previousRenderer }

        let host = MainTabContainerHost()
        host.bar = .init(height: 0)
        let frame = NSRect(x: 0, y: 0, width: 380, height: 700)
        host._frameRect = frame
        host.loadViewIfNeeded()

        let stickers: [(LocalAnimatedSticker, String)] = [
            (.tab_contacts, "Contacts"),
            (.tab_chats, "Chats"),
            (.tab_settings, "Settings"),
        ]
        var items: [TabAnimatedItem] = []
        for (sticker, title) in stickers {
            let page = Page()
            page.bar = .init(height: 0)
            let icon = solidIcon()
            let item = TabAnimatedItem(sticker, image: icon, selectedImage: icon, controller: page)
            item.accessibilityTitle = title
            host.add(tab: item)
            items.append(item)
        }

        let lightTheme = LoomTheme(
            colors: [
                "text": NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1).cgColor,
                "accentIcon": NSColor(srgbRed: 0x24 / 255.0, green: 0x81 / 255.0, blue: 0xcc / 255.0, alpha: 1).cgColor,
                "background": NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1).cgColor,
                "card": NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1).cgColor,
            ],
            isDark: false
        )
        let darkTheme = LoomTheme(
            colors: [
                "text": NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1).cgColor,
                "accentIcon": NSColor(srgbRed: 0x4d / 255.0, green: 0xa3 / 255.0, blue: 1, alpha: 1).cgColor,
                "background": NSColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1).cgColor,
                "card": NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1).cgColor,
            ],
            isDark: true
        )
        let environment = LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: lightTheme, localize: { $0 })
        }
        let chrome = try XCTUnwrap(makeMainTabBarChrome(container: host, context: nil, environment: environment, menus: nil))
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        window.contentView = host.view
        host.surface.install(chrome)
        host.updateFrame(frame, transition: .immediate)
        host.select(index: 2)
        let loomView = try XCTUnwrap(chrome.screen.loomView)

        func settle() {
            let turn = expectation(description: "main queue")
            DispatchQueue.main.async { turn.fulfill() }
            wait(for: [turn], timeout: 1)
            loomView.updateNow()
        }
        settle()

        for (index, item) in items.enumerated() {
            let hosted = try XCTUnwrap(mediaLayer(for: item, in: loomView)?.hosted as? MainTabLottieLayer)
            let image = try XCTUnwrap(cgImage(from: hosted.layer.contents))
            let rgba = centerPixelRGBA(image)
            if index == 2 {
                assertRGBA(rgba, (0x24, 0x81, 0xcc, 255))
            } else {
                assertRGBA(rgba, (0, 0, 0, 255))
            }
        }

        host.select(index: 0)
        settle()
        let newlySelected = try XCTUnwrap(cgImage(from: (mediaLayer(for: items[0], in: loomView)?.hosted as? MainTabLottieLayer)?.layer.contents))
        let deselected = try XCTUnwrap(cgImage(from: (mediaLayer(for: items[2], in: loomView)?.hosted as? MainTabLottieLayer)?.layer.contents))
        assertRGBA(centerPixelRGBA(newlySelected), (0x24, 0x81, 0xcc, 255))
        assertRGBA(centerPixelRGBA(deselected), (0, 0, 0, 255))

        loomView.update(theme: LoomUIContext(theme: darkTheme, localize: { $0 }))
        settle()
        let darkUnselected = try XCTUnwrap(cgImage(from: (mediaLayer(for: items[1], in: loomView)?.hosted as? MainTabLottieLayer)?.layer.contents))
        let darkSelected = try XCTUnwrap(cgImage(from: (mediaLayer(for: items[0], in: loomView)?.hosted as? MainTabLottieLayer)?.layer.contents))
        assertRGBA(centerPixelRGBA(darkUnselected), (255, 255, 255, 255))
        assertRGBA(centerPixelRGBA(darkSelected), (0x4d, 0xa3, 255, 255))
    }

    func testAnimatedTabIconsRenderTintedStaticFallbackWhenLottieRendererIsUnavailable() throws {
        try verifyAnimatedTabFallback(renderer: nil)
    }

    func testAnimatedTabIconsRenderTintedStaticFallbackWhenLottieRendererFails() throws {
        try verifyAnimatedTabFallback(renderer: { _, _, _ in nil })
    }

    func testClampedDeviceColorStaysWithinUnitRange() {
        let extended = NSColor(srgbRed: -0.25, green: 1.35, blue: 0.5, alpha: 1.2).cgColor
        let clamped = MainTabLottieLayer.clampedDeviceColor(extended)
        XCTAssertGreaterThanOrEqual(clamped.redComponent, 0)
        XCTAssertLessThanOrEqual(clamped.redComponent, 1)
        XCTAssertGreaterThanOrEqual(clamped.greenComponent, 0)
        XCTAssertLessThanOrEqual(clamped.greenComponent, 1)
        XCTAssertGreaterThanOrEqual(clamped.blueComponent, 0)
        XCTAssertLessThanOrEqual(clamped.blueComponent, 1)
        XCTAssertGreaterThanOrEqual(clamped.alphaComponent, 0)
        XCTAssertLessThanOrEqual(clamped.alphaComponent, 1)
    }
}
