import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
import RegramSignals

final class ChatListLoomFoldersView: View, HorizontalScrollConsuming {
    private(set) var item: ChatListRevealItem?
    var forwardListScroll: ((NSEvent) -> Void)?
    let menus = ChatListRowLoomMenu()
    let menuDisposable = MetaDisposable()
    private let preferencesDisposable = MetaDisposable()
    private let folderText = ChatListFolderStripText()
    private var screen: LoomScreenController?
    private var didLayout = false
    private var atBottom = false
    private var lastFolders: ChatListChromeLoomLibrary.Folders?
    private var lastSelection: ChatListRevealItem.SelectedFolder?
    private var folderDrop: ChatListFolderDropTarget?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsDefaultClipping: Bool { atBottom }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = atBottom ? (theme as? TelegramPresentationTheme)?.colors.background ?? .clear : .clear
    }

    func set(item: ChatListRevealItem, atBottom: Bool = false, animated: Bool) {
        guard self.item !== item || self.atBottom != atBottom || screen == nil else { return }
        self.item = item
        self.atBottom = atBottom
        layer?.masksToBounds = atBottom
        backgroundColor = atBottom ? item.presentation.colors.background : .clear
        guard let context = item.context else { return }
        if screen == nil {
            let state: [String: Value] = ["smoothText": .bool((window ?? context.window).backingScaleFactor == 1), "atBottom": .bool(atBottom)]
            let arguments = LoomScreenArguments(account: context, state: state, native: ["folders": self])
            guard let environment = (context as? LoomUIContextProviding)?.loomUI,
                  let entry = LoomScreenRegistry.entry("chatlist.folders", trust: .app),
                  let configuration = entry.makeConfiguration?(environment, context, arguments),
                  let screen = LoomScreens.make(
                    entry.source, environment: configuration.environment ?? environment, account: context,
                    state: configuration.state.merging(state) { _, caller in caller }, libraries: configuration.libraries,
                    images: configuration.images, hostTextRegistry: folderText.registry
                  ) as? LoomScreenController else { return }
            configuration.configure?(screen)
            self.screen = screen
            addSubview(screen.view)
            registerForDraggedTypes([ChatListFolderDrop.pasteboardType])
            if let view = screen.loomView {
                folderDrop = ChatListFolderDropTarget(context: context, view: view, scrollId: "folderStrip", horizontal: true, targets: { [weak self, weak view] in
                    guard let self, let view, let item = self.item else { return [] }
                    return ChatListFolderDropTarget.stripTargets(item.tabs, in: view)
                })
            }
            screen.loomView?.shouldScroll = { [weak self] event in
                self?.handleStripScroll(event) != true
            }
            preferencesDisposable.set((regramPreferenceChanges(accountId: context.peerId.toInt64(), keys: ["compactFolderNames", "features.hideFolderUnreadCount", "features.chatListFolderTabDisplayMode", "allChatsHidden", "native.foldersAtBottom"]) |> deliverOnMainQueue).start(next: { [weak self] _ in
                self?.refreshFolders(animated: false)
            }))
            needsLayout = true
        } else {
            screen?.set("atBottom", .bool(atBottom))
        }
        refreshFolders(animated: animated)
    }

    private func refreshFolders(animated: Bool) {
        guard let item, let context = item.context else { return }
        let folders = ChatListChromeLoomLibrary.folders(tabs: item.tabs, selected: item.selected, counters: item.counters,
                                                      isPremium: context.isPremium, presentation: item.presentation, text: folderText,
                                                      accountId: context.peerId.toInt64())
        let selection = item.selectedFolder
        let shouldReveal = didLayout && selection != nil && selection != lastSelection
        lastSelection = selection
        if folders != lastFolders || shouldReveal {
            lastFolders = folders
            _ = screen?.handle("folders", folders.arguments + [.bool(didLayout), .bool(shouldReveal)])
        }
    }

    func showMenu(_ items: [ContextMenuItem], tab: ChatListFilter, event: NSEvent?) {
        guard let screen, let view = screen.loomView else { return }
        let id = "folder." + String(ChatListUIHooks.shared.chatListFilterId(tab))
        var options = LoomMenuOptions(event: event, anchor: view.popoverAnchor(id: id))
        options.style = LoomMenuDocument.style(.current(theme.colors))
        if let context = item?.context {
            ChatListRowLoomMenu.configureMedia(in: &options, for: items, context: context)
        }
        let presented = menus.present(items, in: view, options: options) { records in
            _ = screen.handle("folderMenuItems", [records])
        }
        if !presented, !items.isEmpty, let event = event ?? NSApp.currentEvent {
            let menu = ContextMenu()
            for item in items { menu.addItem(item) }
            AppMenu.show(menu: menu, event: event, for: view)
        }
    }

    override func layout() {
        super.layout()
        screen?.view.frame = NSMakeRect(0, -10, bounds.width, bounds.height + 10)
        if screen != nil, bounds.width > 0 { didLayout = true }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window { screen?.set("smoothText", .bool(window.backingScaleFactor == 1)) }
    }

    override func scrollWheel(with event: NSEvent) {
        if !forwardStoryScrollIfTracking(event) {
            super.scrollWheel(with: event)
        }
    }

    func consumesHorizontalScroll(atWindowPoint point: NSPoint) -> Bool {
        bounds.contains(convert(point, from: nil))
    }

    private func handleStripScroll(_ event: NSEvent) -> Bool {
        if forwardStoryScrollIfTracking(event) { return true }
        let delta = event.scrollingDeltaY
        guard delta != 0, let loomView = screen?.loomView, let strip = loomView.element(id: "folderStrip") else {
            return false
        }
        let offset = strip.scrollOffset.x
        let target = floorToScreenPixels(backingScaleFactor, offset - delta)
        loomView.scroll(strip, byX: target - offset)
        return true
    }

    private func forwardStoryScrollIfTracking(_ event: NSEvent) -> Bool {
        guard let state = item?.getCurrentStoriesState(), case .progress = state, let forwardListScroll else {
            return false
        }
        forwardListScroll(event)
        return true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { folderDrop?.update(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { folderDrop?.update(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { folderDrop?.exit() }
    override func draggingEnded(_ sender: NSDraggingInfo) { folderDrop?.exit() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !(folderDrop?.update(sender).isEmpty ?? true) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { folderDrop?.perform(sender) ?? false }

    override var isHidden: Bool {
        didSet { if isHidden { folderDrop?.exit() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { folderDrop?.exit() }
    }

    deinit {
        folderDrop?.exit()
        menuDisposable.dispose()
        preferencesDisposable.dispose()
    }
}
