import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import LoomUI
import InAppSettings
import AppKit
import TelegramComponents
import TelegramMediaUtils
import EntertainmentUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import ChatUI

final class SupportAccountContext {
    
    private static let persistedOpenAccountsKey = "Regram.MultiWindow.OpenAccountIds"

    private class ExternalChat {
        
        struct Key: Hashable {
            let peerId: PeerId
            let accountId: AccountRecordId
        }
        
        let context: AccountContext
        let parentContext: AccountContext
        let navigation: MajorNavigationController
        let splitView: LoomSplitView
        weak var forumSidebarOwner: ViewController?
        var entertainment: EntertainmentViewController?
        init(context: AccountContext, parentContext: AccountContext, navigation: MajorNavigationController, splitView: LoomSplitView, entertainment: EntertainmentViewController? = nil) {
            self.context = context
            self.parentContext = parentContext
            self.navigation = navigation
            self.splitView = splitView
            self.entertainment = entertainment
        }
    }
    
    var didUpdate:([AccountRecordId])->Void = { _ in }
    
    private let applicationContext: SharedApplicationContext
    
    var accountIds: [AccountRecordId] {
        return contexts.map { $0.context.account.id }
    }
    
    private var contexts:[AuthorizedApplicationContext] = [] {
        didSet {
            self.didUpdate(contexts.map { $0.context.account.id })
        }
    }
    private var openingAccountIds: Set<AccountRecordId> = []
    private var pendingLaunchActions: [AccountRecordId: LaunchNavigation] = [:]
    private var windowObservers: [AccountRecordId: [NSObjectProtocol]] = [:]
    private var pushToTalkHandler: ((NSEvent) -> Bool)?
    private var hasRestoredSession = false

    init(applicationContext: SharedApplicationContext) {
        self.applicationContext = applicationContext
    }
    
    func find(_ id: AccountRecordId) -> AccountContext? {
        if let value = self.contexts.first(where: { $0.context.account.id == id }) {
            return value.context
        }
        return nil
    }

    func findApplicationContext(_ id: AccountRecordId) -> AuthorizedApplicationContext? {
        return self.contexts.first(where: { $0.context.account.id == id })
    }

    func focusedApplicationContext() -> AuthorizedApplicationContext? {
        if let keyWindow = NSApp.keyWindow {
            if let match = self.contexts.first(where: { $0.context.window === keyWindow || keyWindow.parent === $0.context.window }) {
                return match
            }
        }
        if let mainWindow = NSApp.mainWindow {
            if let match = self.contexts.first(where: { $0.context.window === mainWindow || mainWindow.parent === $0.context.window }) {
                return match
            }
        }
        return nil
    }

    func focusedAccountContext() -> AccountContext? {
        if let keyWindow = NSApp.keyWindow {
            if let match = self.contexts.first(where: { $0.context.window === keyWindow || keyWindow.parent === $0.context.window }) {
                return match.context
            }
            if let external = self.externalChats.values.first(where: { $0.context.window === keyWindow || keyWindow.parent === $0.context.window }) {
                return external.context
            }
        }
        if let mainWindow = NSApp.mainWindow {
            if let match = self.contexts.first(where: { $0.context.window === mainWindow || mainWindow.parent === $0.context.window }) {
                return match.context
            }
            if let external = self.externalChats.values.first(where: { $0.context.window === mainWindow || mainWindow.parent === $0.context.window }) {
                return external.context
            }
        }
        return nil
    }

    var hasVisibleWindow: Bool {
        if self.contexts.contains(where: { $0.context.window.isVisible && !$0.context.window.isMiniaturized }) {
            return true
        }
        return self.externalChats.values.contains(where: { $0.context.window.isVisible && !$0.context.window.isMiniaturized })
    }

    var firstVisibleWindow: Window? {
        if let context = self.contexts.first(where: { $0.context.window.isVisible && !$0.context.window.isMiniaturized }) {
            return context.context.window
        }
        if let external = self.externalChats.values.first(where: { $0.context.window.isVisible && !$0.context.window.isMiniaturized }) {
            return external.context.window
        }
        return nil
    }

    func applyPushToTalk(_ handler: ((NSEvent) -> Bool)?) {
        self.pushToTalkHandler = handler
        for applicationContext in self.contexts {
            applicationContext.context.window.isPushToTalkEquaivalent = handler
        }
    }

    func persistOpenAccountIdsForRelaunch() {
        let ids = self.contexts.map { $0.context.account.id.int64 }
        if ids.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.persistedOpenAccountsKey)
        } else {
            UserDefaults.standard.set(ids, forKey: Self.persistedOpenAccountsKey)
        }
    }

    func restorePersistedAccountWindowsIfNeeded() {
        guard !self.hasRestoredSession else {
            return
        }
        guard !AppDelegate.previousRunCrashed else {
            self.hasRestoredSession = true
            UserDefaults.standard.removeObject(forKey: Self.persistedOpenAccountsKey)
            return
        }
        guard let stored = UserDefaults.standard.array(forKey: Self.persistedOpenAccountsKey) as? [NSNumber], !stored.isEmpty else {
            self.hasRestoredSession = true
            return
        }
        let targetIds = stored.map { AccountRecordId(rawValue: $0.int64Value) }
        let unlocked = self.applicationContext.notificationManager.isPasscodeLocked
        |> filter { !$0 }
        |> take(1)
        let signal = unlocked
        |> mapToSignal { [weak self] _ -> Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> in
            guard let self else { return .complete() }
            return self.applicationContext.sharedContext.activeAccounts |> take(1)
        }
        |> deliverOnMainQueue
        self.restoreSessionDisposable.set(signal.start(next: { [weak self] primary, accounts, _ in
            guard let self, !self.hasRestoredSession else { return }
            guard appDelegate?.isPasscodeLockedValue() != true else { return }
            self.hasRestoredSession = true
            var remainingValid: [Int64] = []
            for id in targetIds where id != primary?.id {
                if let entry = accounts.first(where: { $0.0 == id }) {
                    remainingValid.append(id.int64)
                    self.open(account: entry.1, activate: false)
                }
            }
            if remainingValid.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.persistedOpenAccountsKey)
            } else {
                UserDefaults.standard.set(remainingValid, forKey: Self.persistedOpenAccountsKey)
            }
        }))
    }
    
    private let disposable: DisposableDict<AccountRecordId> = DisposableDict()
    private let openDisposables: DisposableDict<AccountRecordId> = DisposableDict()
    private let readyDisposables: DisposableDict<AccountRecordId> = DisposableDict()
    private let restoreSessionDisposable = MetaDisposable()
    private let chatDisposable: DisposableDict<ExternalChat.Key> = DisposableDict()
    private let chatReadyDisposable: DisposableDict<ExternalChat.Key> = DisposableDict()
    private let chatThemeDisposable: DisposableDict<ExternalChat.Key> = DisposableDict()
    private let chatTitleDisposable: DisposableDict<ExternalChat.Key> = DisposableDict()

    
    private var externalChats: [ExternalChat.Key : ExternalChat] = [:]
    
    func getExternalContext(peerId: PeerId, accountId: AccountRecordId) -> AccountContext? {
        return self.externalChats[.init(peerId: peerId, accountId: accountId)]?.context
    }
    
    func openChat(peerId: PeerId, parent: AccountContext) {
        if let external = externalChats[.init(peerId: peerId, accountId: parent.account.id)] {
            external.navigation.window?.deminiaturize(nil)
            external.navigation.window?.makeKeyAndOrderFront(nil)
            return
        }
        confirmLockdownChatNavigation(context: parent, peerId: peerId) { [weak self] in
            self?.openAuthorizedChat(peerId: peerId, parent: parent)
        }
    }

    private func openAuthorizedChat(peerId: PeerId, parent: AccountContext) {
        
        if let external = externalChats[.init(peerId: peerId, accountId: parent.account.id)] {
            external.navigation.window?.deminiaturize(nil)
            external.navigation.window?.makeKeyAndOrderFront(nil)
            return
        }
        
        
        let window: Window
        
        let frame = NSScreen.main?.frame ?? NSMakeRect(0, 0, 1920, 1080)
        
        window = Window(contentRect: frame.focus(NSMakeSize(500, 600)), styleMask: [.closable, .miniaturizable, .resizable, .titled], backing: .buffered, defer: true)
        window.minSize = NSMakeSize(400, 550)
        window.isReleasedWhenClosed = false
        

        let context = AccountContext(sharedContext: parent.sharedContext, window: window, account: parent.account, isSupport: false, isExternal: true, initialData: AccountContextInitialData(isPremium: parent.isPremium, appConfiguration: parent.appConfiguration))
        let accountId = context.account.id
        
        
        let out = context.account.loggedOut
        |> filter { $0 }
        |> take(1)
        |> deliverOnMainQueue
        
        self.chatDisposable.set(out.start(next: { [weak self] value in
            self?.close(peerId: peerId, accountId: accountId)
        }), forKey: .init(peerId: peerId, accountId: accountId))
        
        let titlePeers = context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.MainPeer(id: peerId),
            TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)
        )
        let passcodeLocked: Signal<Bool, NoError> = appDelegate?.isPasscodeLocked ?? .single(false)
        let isSavedMessages = peerId == context.peerId
        self.chatTitleDisposable.set(combineLatest(queue: .mainQueue(), titlePeers, passcodeLocked).start(next: { [weak window] peers, locked in
            window?.title = externalChatWindowTitle(chat: peers.0, account: peers.1, isSavedMessages: isSavedMessages, passcodeLocked: locked)
        }), forKey: .init(peerId: peerId, accountId: accountId))

        let chatController = ChatController(context: context, chatLocation: .peer(peerId))
        
        let navigation = MajorNavigationController(EmptyChatViewController.self, chatController, window)
        navigation.alwaysAnimate = true
        navigation._frameRect = window.contentView?.bounds ?? window.bounds
        
        let closedChatNavigation = MajorNavigationController(ViewController.self, ViewController(), window)
        
        context.bindings = AccountContextBindings(rootNavigation: { [weak navigation] () -> MajorNavigationController in
            guard let navigation else {
                return closedChatNavigation
            }
            return navigation
        }, mainController: { () -> MainViewController in
            return parent.bindings.mainViewController
        }, globalSearch: { search, peerId, cached in
            
        }, entertainment: { [weak self, weak context] () -> EntertainmentViewController in
            guard let context = context else {
                fatalError("Cannot use bindings. Account context is not exists")
            }
            guard let external = self?.externalChats[.init(peerId: peerId, accountId: parent.account.id)] else {
                return EntertainmentViewController.init(size: NSZeroSize, context: context)
            }
            if external.entertainment == nil {
                external.entertainment = EntertainmentViewController(size: NSMakeSize(350, 350), context: context)
            }
            return external.entertainment!
        }, switchSplitLayout: { _ in
           
        }, needFullsize: {
           
        }, displayUpgradeProgress: { _ in
                
        })
        
        telegramUpdateTheme(theme, window: window, animated: false)
        let windowControls = DetachedWindowControls.install(on: window)
        let navigationBarEdgeInset: CGFloat = 12
        windowControls.reservedWidthChanged = { [weak navigation] width in
            navigation?.navigationBarLeftPosition = max(0, width - navigationBarEdgeInset)
        }

        let splitView = LoomSplitView(frame: window.contentView?.bounds ?? window.bounds)
        splitView.canChangeState = false
        splitView.autoresizingMask = [.width, .height]
        self.externalChats[.init(peerId: peerId, accountId: context.account.id)] = ExternalChat(context: context, parentContext: parent, navigation: navigation, splitView: splitView)
        window.contentView?.addSubview(splitView)
        splitView.add(pane: navigation, proportion: LoomSplitProportion(min: splitView.bounds.width, max: .greatestFiniteMagnitude))
        splitView.needsLayout = true
        windowControls.bringToFront()
        splitView.layoutSubtreeIfNeeded()
        self.chatThemeDisposable.set((themeSignal |> deliverOnMainQueue).start(next: { [weak windowControls] theme in
            windowControls?.updateTheme(theme)
        }), forKey: .init(peerId: peerId, accountId: accountId))
        self.chatReadyDisposable.set(chatController.ready.get().start(next: { [weak window] _ in
            window?.makeKeyAndOrderFront(self)
        }), forKey: .init(peerId: peerId, accountId: accountId))
        
        window.closeInterceptor = { [weak self] in
            self?.close(peerId: peerId, accountId: accountId)
            return true
        }
        
        window.set(handler: { _ -> KeyHandlerResult in
            appDelegate?.sharedApplicationContextValue?.notificationManager.updatePasslock(parent.sharedContext.accountManager.transaction { transaction -> Bool in
                return transaction.getAccessChallengeData() != .none
            })
            return .invoked
        }, with: navigation, for: .L, priority: .supreme, modifierFlags: [.command])

        
        var toRemove:[ViewController] = []
        parent.bindings.rootNavigation().enumerateControllers({ controller, index in
            if let controller = controller as? ChatController {
                if controller.chatLocation.peerId == peerId {
                    toRemove.append(controller)
                }
            }
            return true
        })
        for remove in toRemove {
            parent.bindings.rootNavigation().removeImmediately(remove)
        }
        


    }
    
    func setForumSidebar(context: AccountContext, owner: ViewController, controller: ViewController?, open: Bool) {
        guard let external = externalChats.values.first(where: { $0.context === context }),
              external.navigation.controller === owner || external.forumSidebarOwner === owner else { return }
        external.forumSidebarOwner = controller == nil ? nil : owner
        let selected = external.navigation.controller === owner && open ? controller : nil
        external.splitView.setTrailing(pane: selected, width: selected == nil ? 0 : EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: selected == nil ? 0 : 380, animated: true, overlayWhenNarrow: true, owner: owner)
    }

    private func initialWindowFrame() -> NSRect {
        let referenceWindow: NSWindow? = self.contexts.last?.context.window ?? appDelegate?.window
        let visibleFrame = referenceWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSMakeRect(0, 0, 1440, 900)
        let refSize = referenceWindow?.frame.size ?? NSMakeSize(800, 650)
        let width = min(visibleFrame.width, max(800, refSize.width))
        let height = min(visibleFrame.height, max(650, refSize.height))
        if let referenceFrame = referenceWindow?.frame {
            let gap: CGFloat = 16
            let rightX = referenceFrame.maxX + gap
            if rightX + width <= visibleFrame.maxX {
                return NSMakeRect(rightX, max(visibleFrame.minY, min(referenceFrame.minY, visibleFrame.maxY - height)), width, height)
            }
            let leftX = referenceFrame.minX - gap - width
            if leftX >= visibleFrame.minX {
                return NSMakeRect(leftX, max(visibleFrame.minY, min(referenceFrame.minY, visibleFrame.maxY - height)), width, height)
            }
            let step: CGFloat = 36
            let cascadedX = min(max(visibleFrame.minX, referenceFrame.minX + step), max(visibleFrame.minX, visibleFrame.maxX - width))
            let cascadedY = max(visibleFrame.minY, min(referenceFrame.minY - step, visibleFrame.maxY - height))
            return NSMakeRect(cascadedX, cascadedY, width, height)
        }
        return NSMakeRect(
            visibleFrame.minX + floor((visibleFrame.width - width) / 2),
            visibleFrame.minY + floor((visibleFrame.height - height) / 2),
            width,
            height
        )
    }

    func open(account: Account, launchAction: LaunchNavigation? = nil, activate: Bool = true) {
        if let primaryApp = appDelegate?.currentApplicationContext, primaryApp.context.account.id == account.id {
            primaryApp.context.focus()
            if let launchAction {
                primaryApp.performLaunchNavigation(launchAction)
            }
            return
        }

        if let existing = self.contexts.first(where: { $0.context.account.id == account.id }) {
            existing.context.focus()
            if let launchAction {
                existing.performLaunchNavigation(launchAction)
            }
            return
        }

        if let launchAction {
            self.pendingLaunchActions[account.id] = launchAction
        }
        guard !self.openingAccountIds.contains(account.id) else {
            return
        }
        self.openingAccountIds.insert(account.id)

        let showTags = TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags())

        let initialData = account.postbox.transaction { transaction -> AccountContextInitialData in
            return AccountContextInitialData.read(transaction, peerId: account.peerId)
        }
        let data = combineLatest(TelegramEngine(account: account).peers.updatedChatListFilters(), chatListFolderSettings(account.postbox), showTags, initialData, account.loggedOut) |> map {
            return (ChatListFolders(list: $0, sidebar: $1.sidebar, showTags: $2), $3, $4)
        }
        |> deliverOnMainQueue
        |> take(1)
        
        self.openDisposables.set(data.start(next: { [weak self] folders, initialData, isLoggedOut in
            guard let self else { return }
            self.openingAccountIds.remove(account.id)
            let pendingAction = self.pendingLaunchActions.removeValue(forKey: account.id)
            guard !isLoggedOut else { return }

            if let primaryApp = appDelegate?.currentApplicationContext, primaryApp.context.account.id == account.id {
                primaryApp.context.focus()
                if let pendingAction {
                    primaryApp.performLaunchNavigation(pendingAction)
                }
                return
            }

            if let existing = self.contexts.first(where: { $0.context.account.id == account.id }) {
                existing.context.focus()
                if let pendingAction {
                    existing.performLaunchNavigation(pendingAction)
                }
                return
            }
            
            let sharedContext = self.applicationContext.sharedContext
            
            let initialFrame = self.initialWindowFrame()
            let window = AppWindow(contentRect: initialFrame, styleMask: [.closable, .miniaturizable, .resizable, .titled, .fullSizeContentView], backing: .buffered, defer: false)
            window.tabbingMode = .disallowed
            window.isOpaque = true
            window.isReleasedWhenClosed = false
            window.minSize = NSMakeSize(400, 550)
            window.delegate = appDelegate

            let contentView = FlippableView(frame: NSMakeRect(0, 0, initialFrame.width, initialFrame.height))
            contentView.flip = false
            contentView.wantsLayer = true
            contentView.autoresizingMask = [.width, .height]
            contentView.autoresizesSubviews = true
            window.contentView = contentView

            window.name = "AccountWindow.\(account.id.int64)"
            window.initSaver()
            if window.frame.width < 400 || window.frame.height < 550 {
                window.setFrame(NSMakeRect(window.frame.minX, window.frame.minY, max(400, window.frame.width), max(550, window.frame.height)), display: false)
            }
            if !window.isFullScreen {
                window.clampToScreen()
            }
            window.applyChrome(window.frame.width < 650 ? .compact : .standard)
            window.isPushToTalkEquaivalent = self.pushToTalkHandler

            let center = NotificationCenter.default
            var observers: [NSObjectProtocol] = []
            observers.append(center.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak window] _ in
                if let window, window.isKeyWindow {
                    System.updateScaleFactor(window.backingScaleFactor)
                }
            })
            observers.append(center.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main) { _ in
                appDelegate?.updateDisplayColorSpace()
            })
            observers.append(center.addObserver(forName: NSWindow.didChangeScreenProfileNotification, object: window, queue: .main) { _ in
                appDelegate?.updateDisplayColorSpace()
            })
            observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { _ in
                appDelegate?.ensureMetalEngineRootLayerAttached()
            })
            self.windowObservers[account.id] = observers

            let launchSettings: LaunchSettings
            if let pendingAction {
                launchSettings = LaunchSettings(applyText: nil, previousText: nil, navigation: pendingAction)
            } else {
                launchSettings = LaunchSettings.defaultSettings
            }

            let context = AccountContext(sharedContext: sharedContext, window: window, account: account, isSupport: true, initialData: initialData)
            let applicationContext = AuthorizedApplicationContext(window: window, context: context, launchSettings: launchSettings, callSession: sharedContext.getCrossAccountCallSession(), groupCallContext: sharedContext.getCrossAccountGroupCall(), inlinePlayerContext: sharedContext.getCrossInlinePlayer(), folders: folders)

            let out = account.loggedOut
            |> filter { $0 }
            |> take(1)
            |> deliverOnMainQueue
            
            self.disposable.set(out.start(next: { [weak self] _ in
                self?.close(accountId: account.id)
            }), forKey: account.id)
            
            window.contentView?.addSubview(applicationContext.rootView, positioned: .below, relativeTo: window.contentView?.subviews.first)

            window.closeInterceptor = { [weak self] in
                self?.close(accountId: account.id)
                return true
            }

            telegramUpdateTheme(theme, window: window, animated: false)
            applicationContext.applyNewTheme()
            self.contexts.append(applicationContext)

            self.readyDisposables.set(applicationContext.ready.start(next: { [weak self, weak applicationContext, weak window] _ in
                guard let self, let applicationContext, let window else { return }
                self.readyDisposables.set(nil, forKey: account.id)
                applicationContext.runLaunchAction()
                if activate {
                    window.makeKeyAndOrderFront(self)
                    window.deminiaturize(nil)
                    NSApp.activate(ignoringOtherApps: true)
                } else {
                    window.orderFront(self)
                }
                appDelegate?.ensureMetalEngineRootLayerAttached()
            }), forKey: account.id)
        }), forKey: account.id)
        
    }
    
    func close(peerId: PeerId, accountId: AccountRecordId) {
        let key = ExternalChat.Key(peerId: peerId, accountId: accountId)
        self.chatDisposable.set(nil, forKey: key)
        self.chatReadyDisposable.set(nil, forKey: key)
        self.chatThemeDisposable.set(nil, forKey: key)
        self.chatTitleDisposable.set(nil, forKey: key)
        let external = self.externalChats.removeValue(forKey: key)
        if let external, let window = external.navigation.window {
            (external.navigation.controller as? ChatController)?.chatInteraction.saveState(sync: true)
            closeAllModals(window: window)
            closeAllPopovers(for: window)
            window.closeInterceptor = nil
            window.rootViewController = nil
            window.removeAllHandlers(for: external.navigation)
        }
        external?.navigation.window?.orderOut(nil)
        external?.navigation.window?.contentView?.removeAllSubviews()
    }
    
    func close(account: Account) {
        self.close(accountId: account.id)
    }

    func close(accountId: AccountRecordId) {
        self.openingAccountIds.remove(accountId)
        self.pendingLaunchActions.removeValue(forKey: accountId)
        self.openDisposables.set(nil, forKey: accountId)
        self.readyDisposables.set(nil, forKey: accountId)
        self.disposable.set(nil, forKey: accountId)
        if let observers = self.windowObservers.removeValue(forKey: accountId) {
            let center = NotificationCenter.default
            for observer in observers {
                center.removeObserver(observer)
            }
        }
        let matchingExternalKeys = self.externalChats.keys.filter { $0.accountId == accountId }
        for key in matchingExternalKeys {
            self.close(peerId: key.peerId, accountId: key.accountId)
        }
        guard let index = self.contexts.firstIndex(where: { $0.context.account.id == accountId }) else {
            return
        }
        let value = self.contexts.remove(at: index)
        let window = value.context.window
        (value.context.bindings.rootNavigation().controller as? ChatController)?.chatInteraction.saveState(sync: true)
        closeAllModals(window: window)
        closeAllPopovers(for: window)
        window.closeInterceptor = nil
        window.isPushToTalkEquaivalent = nil
        window.delegate = nil
        window.rootViewController = nil
        value.rootView.removeFromSuperview()
        window.contentView?.removeAllSubviews()
        window.orderOut(nil)
        appDelegate?.ensureMetalEngineRootLayerAttached()
    }
    
    func enumerateAccountContext(_ f:(AccountContext)->Void) {
        for context in contexts {
            f(context.context)
        }
    }
    
    func enumerateExternalChatContext(_ f:(AccountContext)->Void) {
        for (_, value) in externalChats {
            f(value.context)
        }
    }
    func enumerateApplicationContext(_ f:(AuthorizedApplicationContext)->Void) {
        for context in contexts {
            f(context)
        }
    }
    
    deinit {
        disposable.dispose()
        openDisposables.dispose()
        readyDisposables.dispose()
        restoreSessionDisposable.dispose()
        chatDisposable.dispose()
        chatReadyDisposable.dispose()
        chatThemeDisposable.dispose()
        chatTitleDisposable.dispose()
        let center = NotificationCenter.default
        for observers in windowObservers.values {
            for observer in observers {
                center.removeObserver(observer)
            }
        }
    }
}

private func externalChatWindowTitle(chat: EnginePeer?, account: EnginePeer?, isSavedMessages: Bool, passcodeLocked: Bool) -> String {
    let chatTitle: String
    if passcodeLocked {
        chatTitle = appName
    } else if isSavedMessages {
        chatTitle = L.peer.savedMessages
    } else if let chat {
        chatTitle = chat._asPeer().displayTitle
    } else {
        chatTitle = appName
    }
    guard let account else { return chatTitle }
    return chatTitle + " @ " + account._asPeer().compactDisplayTitle
}
