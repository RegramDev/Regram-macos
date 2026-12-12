import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import RegramCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private enum RegramScreenIdentifierStore {
    private static let lock = NSLock()
    private static let table = NSMapTable<ViewController, NSString>.weakToStrongObjects()

    static func set(_ identifier: String, for controller: ViewController) {
        lock.lock()
        table.setObject(identifier as NSString, forKey: controller)
        lock.unlock()
    }

    static func get(for controller: ViewController) -> String? {
        lock.lock()
        let value = table.object(forKey: controller) as String?
        lock.unlock()
        return value
    }
}

public func regramLoomScreenIdentifier(_ controller: ViewController) -> String? {
    if let id = RegramScreenIdentifierStore.get(for: controller) {
        return id
    }
    if let modal = controller as? LoomModalController {
        return RegramScreenIdentifierStore.get(for: modal.screen)
    }
    return nil
}

func tagRegramLoomScreen(_ controller: ViewController, identifier: String) {
    RegramScreenIdentifierStore.set(identifier, for: controller)
    if let modal = controller as? LoomModalController {
        RegramScreenIdentifierStore.set(identifier, for: modal.screen)
    }
}

final class RegramLoomImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private let lock = NSLock()
    private var photos: [String: CGImage] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func setPhotos(_ next: [String: CGImage]) {
        lock.lock()
        photos = next
        lock.unlock()
    }

    func handles(_ name: String) -> Bool {
        if name.hasPrefix("regram:") { return true }
        return fallback?.handles(name) ?? false
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("regram:") && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix("regram:"), let fallback else {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback.appliesTransforms(name)
            ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
            : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("regram:cat:") {
            let raw = String(name.dropFirst("regram:cat:".count))
            let image = RegramCategory(rawValue: raw).flatMap { RegramSettingsArtwork.category($0) }
            update(image, false)
            return nil
        }
        if name.hasPrefix("regram:sym:") {
            let symbol = String(name.dropFirst("regram:sym:".count))
            update(RegramSettingsArtwork.symbolImage(symbol), false)
            return nil
        }
        if name.hasPrefix("regram:photo:") {
            let key = String(name.dropFirst("regram:photo:".count))
            lock.lock()
            let image = photos[key]
            lock.unlock()
            update(image, false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        if name.hasPrefix("regram:cat:") || name.hasPrefix("regram:sym:") {
            return CGSize(width: 24, height: 24)
        }
        if name.hasPrefix("regram:photo:") {
            let key = String(name.dropFirst("regram:photo:".count))
            lock.lock()
            let image = photos[key]
            lock.unlock()
            guard let image else { return nil }
            let factor = max(1, scale)
            return CGSize(width: CGFloat(image.width) / factor, height: CGFloat(image.height) / factor)
        }
        return fallback?.imageSize(name, scale: scale)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func contentIdentity(_ name: String) -> String {
        if name.hasPrefix("regram:sym:") {
            return "\(name):\(theme.colors.isDark ? 1 : 0):\(theme.colors.accent.hexString)"
        }
        if name.hasPrefix("regram:") { return name }
        return fallback?.contentIdentity(name) ?? name
    }
}

func regramLoomHighlightSpans(_ title: String, query: String, language: String, baseColor: String = "text") -> Value {
    let tokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
    guard !title.isEmpty, !tokens.isEmpty else { return .null }
    let locale = Locale(identifier: language)
    var ranges: [Range<String.Index>] = []
    for token in tokens {
        var searchRange = title.startIndex..<title.endIndex
        while let found = title.range(of: token, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: searchRange, locale: locale) {
            ranges.append(found)
            if found.upperBound >= title.endIndex { break }
            searchRange = found.upperBound..<title.endIndex
        }
    }
    guard !ranges.isEmpty else { return .null }
    ranges.sort { $0.lowerBound < $1.lowerBound }
    var merged: [Range<String.Index>] = []
    for range in ranges {
        if let last = merged.last, range.lowerBound <= last.upperBound {
            merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
        } else {
            merged.append(range)
        }
    }
    var spans: [Value] = []
    var cursor = title.startIndex
    for range in merged {
        if cursor < range.lowerBound {
            spans.append(.record(["text": .string(String(title[cursor..<range.lowerBound])), "color": .string(baseColor)]))
        }
        spans.append(.record(["text": .string(String(title[range])), "color": .string("accent"), "weight": .string("semibold")]))
        cursor = range.upperBound
    }
    if cursor < title.endIndex {
        spans.append(.record(["text": .string(String(title[cursor..<title.endIndex])), "color": .string(baseColor)]))
    }
    return .list(Array(spans.prefix(LoomSpans.maxSpans)))
}

struct RegramLoomMenuChoice: Equatable {
    let id: String
    let title: String
    let checked: Bool
    let destructive: Bool
    let icon: String?

    init(id: String, title: String, checked: Bool = false, destructive: Bool = false, icon: String? = nil) {
        self.id = id
        self.title = title
        self.checked = checked
        self.destructive = destructive
        self.icon = icon
    }

    var value: Value {
        var record: [String: Value] = [
            "id": .string(id),
            "title": .string(title),
            "checked": .bool(checked),
            "destructive": .bool(destructive)
        ]
        if let icon, !icon.isEmpty {
            record["icon"] = .string(icon)
        }
        return .record(record)
    }
}

struct RegramLoomTab: Equatable {
    let id: String
    let title: String

    var value: Value {
        .record(["id": .string(id), "title": .string(title)])
    }
}

struct RegramLoomDoneBar: Equatable {
    let title: String
    let enabled: Bool
    let loading: Bool
    let hidden: Bool

    init(title: String = "Navigation.Done", enabled: Bool = true, loading: Bool = false, hidden: Bool = true) {
        self.title = title
        self.enabled = enabled
        self.loading = loading
        self.hidden = hidden
    }

    var value: Value {
        .record([
            "title": .string(title),
            "enabled": .bool(enabled),
            "loading": .bool(loading),
            "hidden": .bool(hidden)
        ])
    }
}

struct RegramLoomRow {
    let id: String
    let kind: String
    var title: String = ""
    var desc: String = ""
    var value: String = ""
    var color: String = "text"
    var valueColor: String = "secondary"
    var enabled: Bool = true
    var clickable: Bool = false
    var on: Bool = false
    var loading: Bool = false
    var choices: [RegramLoomMenuChoice] = []
    var menuItems: [RegramLoomMenuChoice] = []
    var slot: Int = 0
    var label: String = ""
    var placeholder: String = ""
    var limit: Int = 0
    var secure: Bool = false
    var prefix: String = ""
    var error: String = ""
    var sliderValue: Double = 0
    var markers: [String] = []
    var date: String = ""
    var footer: String = ""
    var spans: Value = .null
    var selecting: Bool = false
    var selected: Bool = false
    var image: String = ""
    var height: Double = 180
    var concealed: Bool = false

    static func toggle(id: String, title: String, desc: String = "", on: Bool, enabled: Bool = true, menuItems: [RegramLoomMenuChoice] = []) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "switch")
        row.title = title
        row.desc = desc
        row.on = on
        row.enabled = enabled
        row.menuItems = menuItems
        return row
    }

    static func selector(id: String, title: String, value: String, choices: [RegramLoomMenuChoice], enabled: Bool = true) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "selector")
        row.title = title
        row.value = value
        row.choices = choices
        row.enabled = enabled
        return row
    }

    static func link(id: String, title: String, desc: String = "", value: String = "", color: String = "text", valueColor: String = "secondary", enabled: Bool = true, menuItems: [RegramLoomMenuChoice] = []) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "link")
        row.title = title
        row.desc = desc
        row.value = value
        row.color = color
        row.valueColor = valueColor
        row.enabled = enabled
        row.menuItems = menuItems
        return row
    }

    static func action(id: String, title: String, desc: String = "", color: String = "accent", loading: Bool = false, enabled: Bool = true, menuItems: [RegramLoomMenuChoice] = []) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "action")
        row.title = title
        row.desc = desc
        row.color = color
        row.loading = loading
        row.enabled = enabled
        row.menuItems = menuItems
        return row
    }

    static func valueRow(id: String, title: String, desc: String = "", value: String = "", color: String = "text", valueColor: String = "secondary", loading: Bool = false, clickable: Bool = false, enabled: Bool = true, menuItems: [RegramLoomMenuChoice] = []) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "value")
        row.title = title
        row.desc = desc
        row.value = value
        row.color = color
        row.valueColor = valueColor
        row.loading = loading
        row.clickable = clickable
        row.enabled = enabled
        row.menuItems = menuItems
        return row
    }

    static func check(id: String, title: String, desc: String = "", on: Bool, color: String = "text", enabled: Bool = true, menuItems: [RegramLoomMenuChoice] = []) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "check")
        row.title = title
        row.desc = desc
        row.on = on
        row.color = color
        row.enabled = enabled
        row.menuItems = menuItems
        return row
    }

    static func input(id: String, slot: Int, label: String = "", placeholder: String = "", limit: Int = 0, secure: Bool = false, prefix: String = "", error: String = "") -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "input")
        row.slot = slot
        row.label = label
        row.placeholder = placeholder
        row.limit = limit
        row.secure = secure
        row.prefix = prefix
        row.error = error
        return row
    }

    static func slider(id: String, title: String = "", value: Double, markers: [String] = [], displayValue: String = "") -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "slider")
        row.title = title
        row.sliderValue = value
        row.markers = markers
        row.value = displayValue
        return row
    }

    static func message(id: String, title: String, date: String = "", desc: String = "", spans: Value = .null, footer: String = "", selecting: Bool = false, selected: Bool = false, menuItems: [RegramLoomMenuChoice] = []) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "message")
        row.title = title
        row.date = date
        row.desc = desc
        row.spans = spans
        row.footer = footer
        row.selecting = selecting
        row.selected = selected
        row.menuItems = menuItems
        return row
    }

    static func photo(id: String, image: String, height: Double = 220, concealed: Bool = false, concealedTitle: String = "") -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "photo")
        row.image = image
        row.height = height
        row.concealed = concealed
        row.title = concealedTitle
        return row
    }

    static func textBlock(id: String, title: String, desc: String = "", spans: Value = .null, color: String = "text", menuItems: [RegramLoomMenuChoice] = []) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "textBlock")
        row.title = title
        row.desc = desc
        row.spans = spans
        row.color = color
        row.menuItems = menuItems
        return row
    }

    static func native(id: String, mediaName: String, height: Double = 224) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "native")
        row.image = mediaName
        row.height = height
        return row
    }

    static func loading(id: String) -> RegramLoomRow {
        RegramLoomRow(id: id, kind: "loading")
    }

    static func empty(id: String, title: String, buttonTitle: String = "", loading: Bool = false) -> RegramLoomRow {
        var row = RegramLoomRow(id: id, kind: "empty")
        row.title = title
        row.value = buttonTitle
        row.loading = loading
        return row
    }

    var loomValue: Value {
        .record([
            "id": .string(id),
            "kind": .string(kind),
            "title": .string(title),
            "desc": .string(desc),
            "value": .string(value),
            "color": .string(color),
            "valueColor": .string(valueColor),
            "enabled": .bool(enabled),
            "clickable": .bool(clickable),
            "on": .bool(on),
            "loading": .bool(loading),
            "choices": .list(choices.map(\.value)),
            "menuItems": .list(menuItems.map(\.value)),
            "slot": .int(slot),
            "label": .string(label),
            "placeholder": .string(placeholder),
            "limit": .int(limit),
            "secure": .bool(secure),
            "prefix": .string(prefix),
            "error": .string(error),
            "sliderValue": .double(sliderValue),
            "markers": .list(markers.map(Value.string)),
            "date": .string(date),
            "footer": .string(footer),
            "spans": spans,
            "selecting": .bool(selecting),
            "selected": .bool(selected),
            "image": .string(image),
            "height": .double(height),
            "concealed": .bool(concealed)
        ])
    }
}

struct RegramLoomSection {
    let id: String
    var header: String = ""
    var footer: String = ""
    var footerRed: Bool = false
    var headerMenu: [RegramLoomMenuChoice] = []
    var rows: [RegramLoomRow] = []

    var loomValue: Value {
        .record([
            "id": .string(id),
            "header": .string(header),
            "footer": .string(footer),
            "footerRed": .bool(footerRed),
            "headerMenu": .list(headerMenu.map(\.value)),
            "rows": .list(rows.map(\.loomValue))
        ])
    }
}

struct RegramLoomFormState {
    var showSearch: Bool = false
    var searchPlaceholder: String = ""
    var tabs: [RegramLoomTab] = []
    var selectedTab: Int = 0
    var sections: [RegramLoomSection] = []
    var doneBar: RegramLoomDoneBar = .init()
    var focusId: String = ""
    var inputSync: Int = 0
    var inputValues: [String] = []
    var shakeId: String = ""
    var shakeRevision: Int = 0
    var searchClearRevision: Int = 0
    var photos: [String: CGImage] = [:]

    var loomValue: Value {
        .record([
            "showSearch": .bool(showSearch),
            "searchPlaceholder": .string(searchPlaceholder),
            "tabs": .list(tabs.map(\.value)),
            "selectedTab": .int(selectedTab),
            "sections": .list(sections.map(\.loomValue)),
            "doneBar": doneBar.value,
            "focusId": .string(focusId),
            "inputSync": .int(inputSync),
            "inputValues": .list(inputValues.map(Value.string)),
            "shakeId": .string(shakeId),
            "shakeRevision": .int(shakeRevision),
            "searchClearRevision": .int(searchClearRevision)
        ])
    }
}

struct RegramLoomFormHandlers {
    var onAppear: () -> Void = {}
    var onDisappear: () -> Void = {}
    var onOpen: (String) -> Void = { _ in }
    var onToggle: (String) -> Void = { _ in }
    var onSelect: (String, String) -> Void = { _, _ in }
    var onMenu: (String, String) -> Void = { _, _ in }
    var onTab: (String) -> Void = { _ in }
    var onSlider: (String, Double) -> Void = { _, _ in }
    var onInput: (String, String) -> Void = { _, _ in }
    var onSubmit: (String) -> Void = { _ in }
    var onSearch: (String) -> Void = { _ in }
    var onDone: () -> Void = {}
}

func RegramLoomFormController(
    context: any AccountContextProtocol,
    title: String,
    identifier: String,
    state: Signal<RegramLoomFormState, NoError>,
    handlers: RegramLoomFormHandlers,
    media: LoomNativeControlFactory? = nil,
    onDeinit: (() -> Void)? = nil
) -> ViewController {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return ViewController()
    }
    let images = RegramLoomImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let libraries = LoomLibraries([LoomTelegramLibraries.regramForm])
    libraries.implementSource("regramForm.state") { _, _, update in
        let disposable = (state |> deliverOnMainQueue).startStrict(next: { form in
            images.setPhotos(form.photos)
            update(form.loomValue)
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("regramForm.appear") { _, _ in handlers.onAppear() }
    libraries.implementAction("regramForm.disappear") { _, _ in handlers.onDisappear() }
    libraries.implementAction("regramForm.open") { args, _ in
        if let id = args.first?.asString { handlers.onOpen(id) }
    }
    libraries.implementAction("regramForm.toggle") { args, _ in
        if let id = args.first?.asString { handlers.onToggle(id) }
    }
    libraries.implementAction("regramForm.select") { args, _ in
        if let id = args.first?.asString, args.count > 1, let choice = args[1].asString {
            handlers.onSelect(id, choice)
        }
    }
    libraries.implementAction("regramForm.menu") { args, _ in
        if let id = args.first?.asString, args.count > 1, let choice = args[1].asString {
            handlers.onMenu(id, choice)
        }
    }
    libraries.implementAction("regramForm.tab") { args, _ in
        if let id = args.first?.asString { handlers.onTab(id) }
    }
    libraries.implementAction("regramForm.slider") { args, _ in
        if let id = args.first?.asString, args.count > 1, let value = args[1].asDouble {
            handlers.onSlider(id, value)
        }
    }
    libraries.implementAction("regramForm.input") { args, _ in
        if let id = args.first?.asString, args.count > 1, let text = args[1].asString {
            handlers.onInput(id, text)
        }
    }
    libraries.implementAction("regramForm.submit") { args, _ in
        if let id = args.first?.asString { handlers.onSubmit(id) }
    }
    libraries.implementAction("regramForm.search") { args, _ in
        if let query = args.first?.asString { handlers.onSearch(query) }
    }
    libraries.implementAction("regramForm.done") { _, _ in handlers.onDone() }

    guard let controller = LoomScreens.make(
        .bundled(id: "regram.form", bundle: .module),
        environment: environment,
        account: context,
        title: title,
        libraries: libraries,
        media: media,
        images: images
    ) else {
        return ViewController()
    }
    tagRegramLoomScreen(controller, identifier: identifier)
    if let onDeinit {
        let previous = controller.onDeinit
        controller.onDeinit = {
            onDeinit()
            previous?()
        }
    }
    return controller
}

func RegramLoomModalController(
    context: any AccountContextProtocol,
    title: String,
    identifier: String,
    state: Signal<RegramLoomFormState, NoError>,
    onOpen: @escaping (String) -> Void,
    onDeinit: (() -> Void)? = nil
) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let libraries = LoomLibraries([LoomTelegramLibraries.regramForm])
    libraries.implementSource("regramForm.state") { _, _, update in
        let disposable = (state |> deliverOnMainQueue).startStrict(next: { form in
            update(form.loomValue)
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("regramForm.open") { args, _ in
        if let id = args.first?.asString { onOpen(id) }
    }
    guard let modal = LoomScreens.make(
        .bundled(id: "regram.modal", bundle: .module),
        environment: environment,
        account: context,
        title: title,
        libraries: libraries
    ) as? ModalViewController else { return nil }
    tagRegramLoomScreen(modal, identifier: identifier)
    if let onDeinit {
        let previous = modal.onDeinit
        modal.onDeinit = {
            onDeinit()
            previous?()
        }
    }
    return modal
}

final class RegramLoomDeclarativePage {
    var sections: [RegramLoomSection] = []
    private var openHandlers: [String: () -> Void] = [:]
    private var toggleHandlers: [String: () -> Void] = [:]
    private var selectHandlers: [String: (String) -> Void] = [:]
    private var menuHandlers: [String: (String) -> Void] = [:]
    private var sliderHandlers: [String: (Double) -> Void] = [:]
    private var inputHandlers: [String: (String) -> Void] = [:]
    private var submitHandlers: [String: () -> Void] = [:]
    private var inputValues: [String] = []
    var photos: [String: CGImage] = [:]

    func section(id: String? = nil, header: String = "", footer: String = "", footerRed: Bool = false, headerMenu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [], _ build: (inout [RegramLoomRow]) -> Void) {
        let sectionId = id ?? "section_\(sections.count)"
        var rows: [RegramLoomRow] = []
        build(&rows)
        let choices = headerMenu.map { item -> RegramLoomMenuChoice in
            RegramLoomMenuChoice(id: item.id, title: item.title, destructive: item.destructive)
        }
        if !headerMenu.isEmpty {
            let map = Dictionary(uniqueKeysWithValues: headerMenu.map { ($0.id, $0.handler) })
            menuHandlers[sectionId] = { choiceId in map[choiceId]?() }
        }
        sections.append(RegramLoomSection(id: sectionId, header: header, footer: footer, footerRed: footerRed, headerMenu: choices, rows: rows))
    }

    func toggleRow(id: String, title: String, desc: String = "", on: Bool, enabled: Bool = true, menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [], action: @escaping () -> Void) -> RegramLoomRow {
        toggleHandlers[id] = action
        let choices = registerMenu(id: id, items: menu)
        return .toggle(id: id, title: title, desc: desc, on: on, enabled: enabled, menuItems: choices)
    }

    func selectorRow<T: Equatable>(id: String, title: String, current: T, options: [(value: T, title: String)], displayValue: String? = nil, enabled: Bool = true, onSelect: @escaping (T) -> Void) -> RegramLoomRow {
        let currentTitle = displayValue ?? options.first(where: { $0.value == current })?.title ?? options.first?.title ?? ""
        let choices = options.enumerated().map { index, option in
            RegramLoomMenuChoice(id: "\(index)", title: option.title, checked: option.value == current)
        }
        selectHandlers[id] = { choiceId in
            if let index = Int(choiceId), options.indices.contains(index) {
                onSelect(options[index].value)
            }
        }
        return .selector(id: id, title: title, value: currentTitle, choices: choices, enabled: enabled)
    }

    func linkRow(id: String, title: String, desc: String = "", value: String = "", color: String = "text", valueColor: String = "secondary", enabled: Bool = true, menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [], action: @escaping () -> Void) -> RegramLoomRow {
        openHandlers[id] = action
        let choices = registerMenu(id: id, items: menu)
        return .link(id: id, title: title, desc: desc, value: value, color: color, valueColor: valueColor, enabled: enabled, menuItems: choices)
    }

    func actionRow(id: String, title: String, desc: String = "", color: String = "accent", loading: Bool = false, enabled: Bool = true, menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [], action: @escaping () -> Void) -> RegramLoomRow {
        openHandlers[id] = action
        let choices = registerMenu(id: id, items: menu)
        return .action(id: id, title: title, desc: desc, color: color, loading: loading, enabled: enabled, menuItems: choices)
    }

    func valueRow(id: String, title: String, desc: String = "", value: String = "", color: String = "text", valueColor: String = "secondary", loading: Bool = false, enabled: Bool = true, menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [], action: (() -> Void)? = nil) -> RegramLoomRow {
        if let action { openHandlers[id] = action }
        let choices = registerMenu(id: id, items: menu)
        return .valueRow(id: id, title: title, desc: desc, value: value, color: color, valueColor: valueColor, loading: loading, clickable: action != nil, enabled: enabled, menuItems: choices)
    }

    func checkRow(id: String, title: String, desc: String = "", on: Bool, color: String = "text", enabled: Bool = true, menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [], action: @escaping () -> Void) -> RegramLoomRow {
        openHandlers[id] = action
        let choices = registerMenu(id: id, items: menu)
        return .check(id: id, title: title, desc: desc, on: on, color: color, enabled: enabled, menuItems: choices)
    }

    func inputRow(id: String, text: String, label: String = "", placeholder: String = "", limit: Int = 0, secure: Bool = false, prefix: String = "", error: String = "", onChange: @escaping (String) -> Void, onSubmit: (() -> Void)? = nil) -> RegramLoomRow {
        let slot = min(inputValues.count, 11)
        if inputValues.count <= slot {
            inputValues.append(text)
        } else {
            inputValues[slot] = text
        }
        inputHandlers[id] = onChange
        if let onSubmit { submitHandlers[id] = onSubmit }
        return .input(id: id, slot: slot, label: label, placeholder: placeholder, limit: limit, secure: secure, prefix: prefix, error: error)
    }

    func sliderRow(id: String, title: String = "", value: Double, markers: [String] = [], displayValue: String = "", onChange: @escaping (Double) -> Void) -> RegramLoomRow {
        sliderHandlers[id] = onChange
        return .slider(id: id, title: title, value: value, markers: markers, displayValue: displayValue)
    }

    func messageRow(id: String, title: String, date: String = "", desc: String = "", spans: Value = .null, footer: String = "", selecting: Bool = false, selected: Bool = false, menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [], action: @escaping () -> Void) -> RegramLoomRow {
        openHandlers[id] = action
        let choices = registerMenu(id: id, items: menu)
        return .message(id: id, title: title, date: date, desc: desc, spans: spans, footer: footer, selecting: selecting, selected: selected, menuItems: choices)
    }

    func photoRow(id: String, photoKey: String, image: CGImage, height: Double = 220, concealed: Bool = false, concealedTitle: String = "", action: (() -> Void)? = nil) -> RegramLoomRow {
        photos[photoKey] = image
        if let action { openHandlers[id] = action }
        return .photo(id: id, image: "regram:photo:" + photoKey, height: height, concealed: concealed, concealedTitle: concealedTitle)
    }

    func textBlockRow(id: String, title: String, desc: String = "", spans: Value = .null, color: String = "text", menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = []) -> RegramLoomRow {
        let choices = registerMenu(id: id, items: menu)
        return .textBlock(id: id, title: title, desc: desc, spans: spans, color: color, menuItems: choices)
    }

    func emptyRow(id: String, title: String, buttonTitle: String = "", loading: Bool = false, action: (() -> Void)? = nil) -> RegramLoomRow {
        if let action { openHandlers[id] = action }
        return .empty(id: id, title: title, buttonTitle: buttonTitle, loading: loading)
    }

    private func registerMenu(id: String, items: [(id: String, title: String, destructive: Bool, handler: () -> Void)]) -> [RegramLoomMenuChoice] {
        guard !items.isEmpty else { return [] }
        let map = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.handler) })
        menuHandlers[id] = { choiceId in map[choiceId]?() }
        return items.map { RegramLoomMenuChoice(id: $0.id, title: $0.title, destructive: $0.destructive) }
    }

    func resolveFocusId(_ item: String?) -> String {
        guard let item, !item.isEmpty else { return "" }
        let target = ["nyStyleSnow", "nyStyleLightning"].contains(item) ? "nyStyle" : item
        let suffix = "." + target
        for section in sections {
            for row in section.rows {
                if row.id == target || row.id.hasSuffix(suffix) {
                    return row.id
                }
            }
        }
        return ""
    }

    func buildState(
        showSearch: Bool = false,
        searchPlaceholder: String = "",
        tabs: [RegramLoomTab] = [],
        selectedTab: Int = 0,
        doneBar: RegramLoomDoneBar = .init(),
        focusId: String = "",
        focusItem: String? = nil,
        inputSync: Int = 0,
        shakeId: String = "",
        shakeRevision: Int = 0,
        searchClearRevision: Int = 0
    ) -> RegramLoomFormState {
        let resolvedFocus = !focusId.isEmpty ? focusId : resolveFocusId(focusItem)
        return RegramLoomFormState(
            showSearch: showSearch,
            searchPlaceholder: searchPlaceholder,
            tabs: tabs,
            selectedTab: selectedTab,
            sections: sections,
            doneBar: doneBar,
            focusId: resolvedFocus,
            inputSync: inputSync,
            inputValues: inputValues,
            shakeId: shakeId,
            shakeRevision: shakeRevision,
            searchClearRevision: searchClearRevision,
            photos: photos
        )
    }

    func dispatchOpen(_ id: String) { openHandlers[id]?() }
    func dispatchToggle(_ id: String) { toggleHandlers[id]?() }
    func dispatchSelect(_ id: String, choiceId: String) { selectHandlers[id]?(choiceId) }
    func dispatchMenu(_ id: String, choiceId: String) { menuHandlers[id]?(choiceId) }
    func dispatchSlider(_ id: String, value: Double) { sliderHandlers[id]?(value) }
    func dispatchInput(_ id: String, text: String) { inputHandlers[id]?(text) }
    func dispatchSubmit(_ id: String) { submitHandlers[id]?() }
}

final class RegramLoomPageControllerHost {
    private var latestPage: RegramLoomDeclarativePage?

    func makeController(
        context: any AccountContextProtocol,
        title: String,
        identifier: String,
        state: Signal<(page: RegramLoomDeclarativePage, form: RegramLoomFormState), NoError>,
        media: LoomNativeControlFactory? = nil,
        onAppear: (() -> Void)? = nil,
        onDisappear: (() -> Void)? = nil,
        onTab: ((String) -> Void)? = nil,
        onSearch: ((String) -> Void)? = nil,
        onDone: (() -> Void)? = nil,
        onDeinit: (() -> Void)? = nil
    ) -> ViewController {
        let mapped = state |> deliverOnMainQueue |> map { [weak self] pair -> RegramLoomFormState in
            self?.latestPage = pair.page
            return pair.form
        }
        var handlers = RegramLoomFormHandlers()
        handlers.onAppear = { onAppear?() }
        handlers.onDisappear = { onDisappear?() }
        handlers.onOpen = { [weak self] id in self?.latestPage?.dispatchOpen(id) }
        handlers.onToggle = { [weak self] id in self?.latestPage?.dispatchToggle(id) }
        handlers.onSelect = { [weak self] id, choice in self?.latestPage?.dispatchSelect(id, choiceId: choice) }
        handlers.onMenu = { [weak self] id, choice in self?.latestPage?.dispatchMenu(id, choiceId: choice) }
        handlers.onTab = { id in onTab?(id) }
        handlers.onSlider = { [weak self] id, value in self?.latestPage?.dispatchSlider(id, value: value) }
        handlers.onInput = { [weak self] id, text in self?.latestPage?.dispatchInput(id, text: text) }
        handlers.onSubmit = { [weak self] id in self?.latestPage?.dispatchSubmit(id) }
        handlers.onSearch = { query in onSearch?(query) }
        handlers.onDone = { onDone?() }
        return RegramLoomFormController(
            context: context,
            title: title,
            identifier: identifier,
            state: mapped,
            handlers: handlers,
            media: media,
            onDeinit: { [self] in
                _ = self
                onDeinit?()
            }
        )
    }
}
