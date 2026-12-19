import RezaUI
import RezaCore
import Localization
import SelectPeersUI
import AppAnalytics
import TelegramContext
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import InputDataUI
import CallsUI
import TelegramCallsCore
import SettingsUI
import PeerInfoUI
import ChatListUI
import Cocoa
import TelegramTheme
import FeatureNavigation
import PremiumUI
import StatisticsUI
import BoostUI
import LocationUI
import MessageTextUtils
import BusinessUI
import ChatExportUI
import PreviewSenderUI
import ChatUI
import AvatarUI
import LoomCore
import LoomUI

private final class StatisticsStoryRingAdapter: LoomHostedLayer {
    private let ring = AvatarStoryIndicatorComponent.IndicatorLayer()
    private let live: Bool

    init(live: Bool) {
        self.live = live
    }

    var layer: CALayer { ring }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
        let component = AvatarStoryIndicatorComponent(stats: .init(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: live), presentation: theme)
        ring.update(component: component, availableSize: size, transition: .immediate)
    }
}

func installFeatureNavigationHooks() {
    var hooks = FeatureNavigationHooks()
    hooks.hasFeatureModal = { kind, modal in
        switch kind {
        case .premiumBoarding:
            return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
        case .previewSender:
            return PreviewSenderLoomLibrary.hasPreviewSenderModal(above: modal)
        }
    }
    hooks.emptyChatControllerType = { EmptyChatViewController.self }
    hooks.isEmptyChatController = isEmptyChatPane
    hooks.emptyChatTakesTyping = { ($0 as? TelegramLoomPluginEmptyChatController)?.takeTyping() ?? false }
    hooks.requestUserLocation = LocationNavigation.requestLocation
    hooks.fullExportRowTitle = fullExportRowTitle
    hooks.fullExportRowInfo = fullExportRowInfo
    hooks.makeGroupAdminsController = { context, peerId in
        return LoomScreens.controller("channel.admins", context: context, native: ["peerId": peerId, "readOnly": true])
    }
    hooks.applyGroupCallResult = { sharedContext, callContext in
        GroupCallUIHooks.shared.applyGroupCallResult(sharedContext, callContext as! (any GroupCallContextProtocol))
    }
    hooks.makePreviewSenderWithContext = { urls, interaction, asMedia, attributedString, presentation, analyticsContext in
        guard let interaction = interaction as? ChatInteraction else { return nil }
        return PreviewSenderController(urls: urls, chatInteraction: interaction, asMedia: asMedia, attributedString: attributedString, presentation: presentation, analyticsContext: analyticsContext, storyAttachment: true)
    }
    hooks.regramSettingsIcon = { RegramSettingsArtwork.entry(dark: theme.colors.isDark) }
    hooks.presentRegramFolderAfterJoining = { context, peerId in RegramPresentFolderPickerAfterJoining(context: context, peerId: peerId) }
    hooks.makeRegramController = { context, page in
        let parts = page?.split(separator: "/", omittingEmptySubsequences: false).map(String.init) ?? []
        if parts.count == 4, parts[0] == "authorMessages", let chatPeerId = Int64(parts[1]), let authorPeerId = Int64(parts[2]), let threadId = Int64(parts[3]), threadId >= 0 {
            return RegramAuthorMessagesController(context: context, chatPeerId: PeerId(chatPeerId), authorPeerId: PeerId(authorPeerId), threadId: threadId == 0 ? nil : threadId)
        }
        if parts.count == 2, parts[0] == "commonGroupMessages", let authorPeerId = Int64(parts[1]) {
            return RegramCommonGroupMessagesController(context: context, authorPeerId: PeerId(authorPeerId))
        }
        if parts.count == 2, ["settings.appearance", "pro.appearance"].contains(parts[0]), parts[1] == "appIcon" {
            return AppAppearanceViewController(context: context, focusOnItemTag: .dockIcon)
        }
        if parts.count == 2, let id = Int64(parts[1]) {
            switch parts[0] {
            case "peerPro": return RegramPeerProSettingsController(context: context, peerId: PeerId(id))
            case "chat": return RegramChatSettingsController(context: context, peerId: PeerId(id))
            case "remark": return RegramGroupRemarkController(context: context, peerId: PeerId(id))
            case "outgoingTranslation": return RegramOutgoingLanguageController(context: context, peerId: PeerId(id))
            case "reSieveRecords":
                if #available(macOS 12, *) { return RegramAdSamplesController(context: context, peerId: PeerId(id)) }
                return nil
            default: break
            }
        }
        return RegramSettingsController(context: context, page: page)
    }
    hooks.makeRegramMessageController = { context, message in RegramEditHistoryController(context: context, message: message) }
    hooks.makeRegramFilterImportController = { context, data in RegramFilterImportController(context: context, data: data) }
    if #available(macOS 12, *) {
        hooks.makeRegramAdSampleController = { context, message in RegramAdSampleController(context: context, message: message) }
    }
    hooks.makeRegramWebTranslationController = { context, url in RegramWebTranslationController(context: context, url: url) }
    var regramHooks = RegramUIHooks()
    #if !APP_STORE
    if Bundle.main.object(forInfoDictionaryKey: "RezaUpdatesDisabled") as? Bool != true {
        regramHooks.makeUpdateController = { context in RegramAppUpdateViewController(account: context) }
    }
    #endif
    regramHooks.restartApplication = { restartRegramApplication() }
    regramHooks.selectChat = { context, selected in
        selectModalPeers(window: context.window, context: context, title: regramLocalizedString("ChatPreferences.SelectChat", languageCode: appCurrentLanguage.primaryLanguage.languageCode), settings: [.contacts, .remote, .groups, .channels], limit: 1, selectedPeerIds: Set(selected.map { [$0] } ?? []))
        |> mapToSignal { ids in ids.first.map { .single($0) } ?? .complete() }
    }
    regramHooks.openPeerInfo = { context, peerId in
        guard let context = context as? AccountContext else { return }
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
    }
    regramHooks.selectChats = { context, selected in
        selectModalPeers(window: context.window, context: context, title: "Reza", settings: [.contacts, .remote, .groups, .channels], selectedPeerIds: Set(selected))
    }
    regramHooks.openPeer = { context, peerId in
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context as! AccountContext, chatLocation: .peer(peerId))
    }
    regramHooks.openMessage = { context, messageId, threadId in
        guard let context = context as? AccountContext else { return }
        let openChat = {
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(messageId.peerId), focusTarget: .init(messageId: messageId))
        }
        guard let threadId else { openChat(); return }
        _ = (context.account.postbox.transaction { $0.getPeer(messageId.peerId) } |> deliverOnMainQueue).start(next: { peer in
            guard let channel = peer as? TelegramChannel else { openChat(); return }
            if channel.flags.contains(.isMonoforum) {
                _ = ForumUI.openTopic(threadId, peerId: messageId.peerId, context: context, messageId: messageId, animated: true, isMonoforum: true).start()
            } else if channel.flags.contains(.isForum) {
                _ = ForumUI.openTopic(threadId, peerId: messageId.peerId, context: context, messageId: messageId, animated: true).start()
            } else {
                openChat()
            }
        })
    }
    regramHooks.openNativeSettings = { context, page in
        let controller: ViewController?
        switch page {
        case "media": controller = LoomScreens.controller("settings.data_storage", context: context)
        case "translation": controller = LoomScreens.controller("settings.language", context: context)
        case "appearance": controller = AppAppearanceViewController(context: context)
        case "folderTags": controller = ChatListFiltersListController(context: context as! AccountContext, focusOnTags: true)
        case "appIcon": controller = AppAppearanceViewController(context: context, focusOnItemTag: .dockIcon)
        case "privacy": controller = LoomScreens.controller("settings.privacy", context: context)
        case "tools": controller = LoomScreens.controller("settings.sessions", context: context)
        case "network": controller = LoomScreens.controller("proxy.list", context: context, native: ["pushController": { (next: ViewController) in context.bindings.rootNavigation().push(next) }])
        default: controller = LoomScreens.controller("settings.general", context: context)
        }
        if let controller {
            context.bindings.rootNavigation().push(controller)
        }
    }
    RegramUIHooks.shared = regramHooks
    FeatureNavigationHooks.install(hooks)
    installBusinessLocationHooks()
    installStatisticsBoostHooks()
}

private func installStatisticsBoostHooks() {
    var hooks = StatisticsBoostHooks()
    hooks.showGiveaway = BoostHooks.showGiveaway
    hooks.showBoostChannel = BoostHooks.showBoostChannel
    hooks.counterBadgeWidth = BoostLoomLibrary.counterBadgeWidth
    hooks.lightningIcon = BoostHooks.lightningImage
    hooks.giveawayTypeImage = BoostHooks.giveawayTypeImage
    hooks.pullMessageText = { message in
        return pullText(from: message).string as String
    }
    hooks.makeStoryRingLayer = { live in
        return StatisticsStoryRingAdapter(live: live)
    }
    StatisticsBoostHooks.install(hooks)
}

private func installBusinessLocationHooks() {
    BusinessLocationHooks.install(BusinessLocationHooks(
        showLocationPicker: LocationNavigation.showBusinessPicker,
        reverseGeocodeAddress: LocationNavigation.reverseGeocodeAddress,
        configureMapView: LocationNavigation.configureMapView,
        dequeueMapPinView: LocationNavigation.dequeueMapPinView
    ))
}
