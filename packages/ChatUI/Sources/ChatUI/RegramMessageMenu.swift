import Cocoa
import FeatureNavigation
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import SwiftSignalKit
import TGUIKit
import InputDataUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Localization
import AlertsUI
import LocalAnimations
import RezaCore
import RezaServices
import ChatHistoryModel
import ChatModeTypes
import MessageUtils

private func menuTitle(_ id: String) -> String {
    regramLocalizedString(id, languageCode: appCurrentLanguage.primaryLanguage.languageCode)
}

func regramOtherMessagesAuthor(
    message: Message,
    peer: Peer?,
    mode: ChatMode,
    chatLocation: ChatLocation,
    isLogInteraction: Bool
) -> Peer? {
    guard let chatPeer = peer,
          chatPeer.isGroup || chatPeer.isSupergroup,
          !chatPeer.isMonoForum,
          !isLogInteraction,
          mode == .history || mode.isThreadMode || mode.isTopicMode,
          chatLocation.threadMsgId != message.id,
          message.id.peerId == chatLocation.peerId,
          !(message.extendedMedia is TelegramMediaAction),
          !Namespaces.Message.allEphemeral.contains(message.id.namespace),
          let author = message.author,
          author.id.id._internalGetInt64Value() != 0 else {
        return nil
    }
    return author
}

func regramMessageMenu(message: Message, messages: [Message], interaction: ChatInteraction, canReply: Bool, canForward: Bool, filterImportData: Data? = nil) -> [ContextMenuItem] {
    let context = interaction.interactionContext
    let accountId = context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let serverCopyProtected = message.containsSecretMedia || message.isCopyProtected(cachedData: interaction.presentation.cachedData)
    let saveProtected = message.containsSecretMedia || !regramCanSaveMessage(message, accountId: accountId, cachedData: interaction.presentation.cachedData)
    let messageText = regramMessageText(message)
    var result: [ContextMenuItem] = []
    if !messageText.isEmpty, !message.containsSecretMedia {
        let speech = RegramMessageSpeech.shared
        let title = speech.isSpeaking(accountId: accountId, messageId: message.id) ? "ios.Native.StopSpeaking" : "ios.Native.Speak"
        result.append(ContextMenuItem(menuTitle(title), handler: {
            speech.toggle(text: messageText, accountId: accountId, messageId: message.id)
        }, itemImage: MenuAnimation.menu_show_info.value).regramAction(.speak))
    }
    if settings["messageBookmarksEnabled"].bool, message.id.namespace == Namespaces.Message.Cloud, message.id.peerId.namespace != Namespaces.Peer.SecretChat, !message.containsSecretMedia {
        let bookmarkId = RGBookmarkMessageId(peerId: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id)
        let bookmark = RGMessageBookmarks.shared.bookmark(accountId: accountId, messageId: bookmarkId)
        result.append(ContextMenuItem(menuTitle(bookmark == nil ? "menu.bookmark" : "menu.editBookmark"), handler: {
            guard RegramPreferences.shared.settings(accountId: accountId)["messageBookmarksEnabled"].bool,
                  let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
            let libraries = LoomLibraries([LoomTelegramLibraries.rezaChatForms])
            let initialTags = bookmark?.tags.joined(separator: ", ") ?? ""
            libraries.implementSource("rezaChatForms.bookmarkTags") { _, _, update in
                update(.record([
                    "initialTags": .string(initialTags),
                    "placeholder": .string(menuTitle("tags"))
                ]))
                return {}
            }
            libraries.implementAction("rezaChatForms.saveBookmarkTags") { args, _ in
                guard RegramPreferences.shared.settings(accountId: accountId)["messageBookmarksEnabled"].bool else { return }
                let raw = args.first?.asString ?? ""
                RGMessageBookmarks.shared.save(accountId: accountId, messageId: bookmarkId, threadId: message.threadId, tags: raw.components(separatedBy: ","))
            }
            if let controller = LoomScreens.make(
                .bundled(id: "reza.bookmarktags", bundle: .module),
                environment: environment,
                account: context,
                title: menuTitle("bookmarks"),
                libraries: libraries
            ) {
                context.bindings.rootNavigation().push(controller)
            }
        }, itemImage: MenuAnimation.menu_bookmark.value).regramAction(.bookmark))
    }
    if message.rgEditHistory != nil {
        result.append(ContextMenuItem(menuTitle("menu.editHistory"), handler: {
            if let controller = FeatureNavigationHooks.shared.makeRegramMessageController(context, message) { context.bindings.rootNavigation().push(controller) }
        }, itemImage: MenuAnimation.menu_edited.value).regramAction(.editHistory))
    }
    let filters = ContextMenu()
    if !messageText.isEmpty {
        filters.addItem(ContextMenuItem(menuTitle("menu.addFilter"), handler: {
            let rule = RGMessageFilterRule(pattern: messageText, peerIds: [message.id.peerId.toInt64()])
            RegramPreferences.shared.update(accountId: accountId) { value in
                var rules = value.filterRules
                if !rules.contains(where: { $0.hasSameDefinition(as: rule) }) { rules.append(rule) }
                value.filterRules = rules
            }
            if let controller = FeatureNavigationHooks.shared.makeRegramController(context, "filters") { context.bindings.rootNavigation().push(controller) }
        }, itemImage: MenuAnimation.menu_plus.value))
    }
    if let author = message.author, author.id != context.peerId {
        filters.addItem(ContextMenuItem(menuTitle("menu.hideSender"), handler: {
            RegramPreferences.shared.update(accountId: accountId) { value in
                var ids = value["blockedPeerIds"].strings
                let id = String(author.id.toInt64())
                if !ids.contains(id) { ids.append(id) }
                value["blockedPeerIds"] = .strings(ids)
            }
        }, itemImage: MenuAnimation.menu_hide.value))
    }
    if let forwardedPeerId = regramForwardedPeerIds(message).first(where: { $0 != context.peerId && $0 != message.author?.id }) {
        filters.addItem(ContextMenuItem(menuTitle("menu.hideOriginalSender"), handler: {
            RegramPreferences.shared.update(accountId: accountId) { value in
                var ids = value["blockedPeerIds"].strings
                let id = String(forwardedPeerId.toInt64())
                if !ids.contains(id) { ids.append(id) }
                value["blockedPeerIds"] = .strings(ids)
            }
        }, itemImage: MenuAnimation.menu_hide.value))
    }
    if let filterImportData, let makeController = FeatureNavigationHooks.shared.makeRegramFilterImportController {
        filters.addItem(ContextMenuItem(menuTitle("MessageFilter.ImportFromBackup"), handler: {
            let allowed = context.account.postbox.transaction { transaction -> Bool in
                guard let current = transaction.getMessage(message.id), current.stableVersion == message.stableVersion else { return false }
                return regramCanSaveMessage(current, accountId: accountId, cachedData: transaction.getPeerCachedData(peerId: current.id.peerId))
            }
            interaction.regramServiceDisposable.set((allowed |> deliverOnMainQueue).start(next: { [weak interaction = interaction] allowed in
                guard let interaction, allowed, !context.isFrozen, interaction.peerId == message.id.peerId,
                      let controller = makeController(context, filterImportData) else { return }
                context.bindings.rootNavigation().push(controller)
            }))
        }, itemImage: MenuAnimation.menu_plus.value))
    }
    let original = rgAdOriginalMessage(message)
    let originalText = regramMessageText(original)
    if !saveProtected, rgCanCorrectAds(original), original.effectivelyIncoming(context.peerId),
       original.id.peerId.namespace == Namespaces.Peer.CloudChannel || original.id.peerId.namespace == Namespaces.Peer.CloudGroup {
        if rgAdMessageWasFiltered(message), !originalText.isEmpty {
            filters.addItem(ContextMenuItem(menuTitle("ReSieve.Original"), handler: {
                showModalText(for: context.window, text: originalText, title: menuTitle("ReSieve.Original"))
            }, itemImage: MenuAnimation.menu_eye.value))
        }
        if let makeController = FeatureNavigationHooks.shared.makeRegramAdSampleController {
            filters.addItem(ContextMenuItem(menuTitle("ReSieve.Correct"), handler: {
                guard let controller = makeController(context, original) else { return }
                context.bindings.rootNavigation().push(controller)
            }, itemImage: MenuAnimation.menu_edited.value))
        }
    }
    if !filters.items.isEmpty { filters.addItem(ContextSeparatorItem()) }
    let revealed = RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: message.id.peerId.toInt64())
    filters.addItem(ContextMenuItem(menuTitle(revealed ? "menu.restoreFilters" : "menu.revealFilters"), handler: {
        RegramTemporaryReveal.shared.setRevealed(!revealed, accountId: accountId, peerId: message.id.peerId.toInt64())
    }, itemImage: MenuAnimation.menu_eye.value))
    filters.addItem(ContextMenuItem(menuTitle("menu.chatSettings"), handler: {
        if let controller = FeatureNavigationHooks.shared.makeRegramController(context, "chat/\(message.id.peerId.toInt64())") { context.bindings.rootNavigation().push(controller) }
    }, itemImage: MenuAnimation.menu_show_info.value))
    let filterItem = ContextMenuItem(menuTitle("menu.addFilter"), itemImage: MenuAnimation.menu_hide.value).regramAction(.addFilter)
    filterItem.submenu = filters
    result.append(filterItem)
    result.append(ContextMenuItem(menuTitle("menu.json"), handler: {
        let details: [String: Any] = ["id": message.id.id, "namespace": message.id.namespace,
                                      "peerId": String(message.id.peerId.toInt64()), "timestamp": message.timestamp,
                                      "text": saveProtected ? "" : messageText, "threadId": message.threadId.map(String.init) ?? "",
                                      "authorId": message.author.map { String($0.id.toInt64()) } ?? "",
                                      "forwardAuthorId": message.forwardInfo?.author.map { String($0.id.toInt64()) } ?? "",
                                      "forwardSourceId": (message.forwardInfo?.source?.id ?? message.forwardInfo?.sourceMessageId?.peerId).map { String($0.toInt64()) } ?? "",
                                      "mediaTypes": regramMessageInspectableMedia(message).map { String(describing: type(of: $0)) }]
        if let data = try? JSONSerialization.data(withJSONObject: details, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }, itemImage: MenuAnimation.menu_copy.value).regramAction(.json))
    if canForward, !serverCopyProtected, message.id.namespace == Namespaces.Message.Cloud, messages.allSatisfy({ canForwardMessage($0, chatInteraction: interaction) }) {
        let forward = ChatForwardMenuAction(chatInteraction: interaction, sources: messages)
        let object = ChatHistoryUIHooks.shared.makeForwardMessagesObjectObserved(context, messages, false, interaction.getMessages, analyticsContext: forward.analyticsContext)
        if canReply, regramCanRepeatHere(messages, interaction: interaction), let peer = interaction.presentation.peer, object.possibilityPerformTo(peer) {
            let action = interaction.captureDeferredSendAction()
            result.append(ContextMenuItem(menuTitle("menu.repeatForward"), handler: {
                guard action.takeIfCurrent() else { return }
                regramRepeatForward(messages, interaction: interaction)
            }, itemImage: MenuAnimation.menu_plus.value).regramAction(.repeatForward))
        }
        if let makeModal = ChatUIHooks.shared.makeForwardMessagesWithoutQuoteShareModal {
            let action = interaction.captureDeferredSendAction()
            result.append(ContextMenuItem(menuTitle("menu.forwardNoQuote"), handler: {
                guard action.takeIfCurrent(), let modal = makeModal(context, messages, interaction.getMessages) else { return }
                showModal(with: modal, for: context.window)
            }, itemImage: MenuAnimation.menu_forward.value).regramAction(.forwardNoQuote))
        }
        if message.id.peerId != context.peerId {
            result.append(ContextMenuItem(menuTitle("menu.saveToCloud"), handler: {
                forward.forward(object, peerId: context.peerId, threadId: nil)
            }, itemImage: MenuAnimation.menu_bookmark.value).regramAction(.saveToCloud))
        }
    } else if serverCopyProtected, !message.containsSecretMedia,
              message.id.namespace == Namespaces.Message.Cloud,
              message.id.peerId.namespace != Namespaces.Peer.SecretChat,
              settings["allowSavingProtectedContent"].bool,
              !regramFilterForceForwardableMessages(messages).isEmpty {
        result.append(ContextMenuItem(menuTitle("ContextMenu.ForceForward"), handler: {
            regramForceForwardMessages(messages, interaction: interaction)
        }, itemImage: MenuAnimation.menu_forward.value))
        if message.id.peerId != context.peerId {
            result.append(ContextMenuItem(menuTitle("menu.saveToCloud"), handler: {
                regramForceForwardMessages(messages, interaction: interaction, directToSavedMessages: true)
            }, itemImage: MenuAnimation.menu_bookmark.value).regramAction(.saveToCloud))
        }
    }
    if canReply, !saveProtected, regramCanRepeatHere(messages, interaction: interaction), regramRepeatCopyMessages(messages, interaction: interaction) != nil {
        let action = interaction.captureDeferredSendAction()
        result.append(ContextMenuItem(menuTitle("menu.repeatCopy"), handler: {
            guard action.takeIfCurrent() else { return }
            regramRepeatCopy(messages, interaction: interaction)
        }, itemImage: MenuAnimation.menu_plus.value).regramAction(.repeatCopy))
    }
    if let author = regramOtherMessagesAuthor(
        message: message,
        peer: interaction.peer,
        mode: interaction.mode,
        chatLocation: interaction.chatLocation,
        isLogInteraction: interaction.isLogInteraction
    ) {
        result.append(ContextMenuItem(menuTitle("menu.otherMessagesFromUser"), handler: { [weak interaction] in
            interaction?.searchPeerMessages(author)
        }, itemImage: MenuAnimation.menu_search.value).regramAction(.otherMessagesFromUser))
    }
    if let selectableAuthor = RegramMessageSelectionPolicy.selectableAuthor(
        message: message,
        peer: interaction.peer,
        mode: interaction.mode,
        chatLocation: interaction.chatLocation,
        isLogInteraction: interaction.isLogInteraction,
        disableSelectAbility: interaction.disableSelectAbility
    ) {
        result.append(ContextMenuItem(menuTitle("menu.selectFromUser"), handler: { [weak interaction] in
            guard let interaction else { return }
            regramSelectAllMessagesFromAuthor(
                authorId: selectableAuthor.id,
                interaction: interaction,
                isSelfAction: selectableAuthor.id == context.peerId
            )
        }, itemImage: MenuAnimation.menu_select_messages.value).regramAction(.selectFromUser))
    }
    if RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(
        peer: interaction.peer,
        mode: interaction.mode,
        isLogInteraction: interaction.isLogInteraction,
        disableSelectAbility: interaction.disableSelectAbility
    ), message.author?.id != context.peerId {
        result.append(ContextMenuItem(menuTitle("menu.selectMyMessages"), handler: { [weak interaction] in
            guard let interaction else { return }
            regramSelectAllMessagesFromAuthor(
                authorId: context.peerId,
                interaction: interaction,
                isSelfAction: true
            )
        }, itemImage: MenuAnimation.menu_select_messages.value).regramAction(.selectMyMessages))
    }
    if settings["showMediaMetadata"].bool, regramMessageInspectableMedia(message).contains(where: { $0 is TelegramMediaImage || $0 is TelegramMediaFile }) {
        result.append(ContextMenuItem(menuTitle("mediaDetails.title"), handler: {
            if let controller = RegramMediaDetailsController(context: context, message: message) {
                context.bindings.rootNavigation().push(controller)
            }
        }, itemImage: MenuAnimation.menu_show_info.value))
    }
    if let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first, file.isVoice || file.isInstantVideo {
        result.append(ContextMenuItem(menuTitle("transcription.tasks"), handler: {
            if let controller = FeatureNavigationHooks.shared.makeRegramController(context, "transcriptionTasks") { context.bindings.rootNavigation().push(controller) }
        }, itemImage: MenuAnimation.menu_show_info.value))
    }
    if !saveProtected, message.id.peerId.namespace != Namespaces.Peer.SecretChat, let url = regramMessageWebURL(message) {
        result.append(ContextMenuItem(menuTitle("webTranslation.action"), handler: {
            if let controller = FeatureNavigationHooks.shared.makeRegramWebTranslationController(context, url) { context.bindings.rootNavigation().push(controller) }
        }, itemImage: MenuAnimation.menu_translate.value))
    }
    return result
}
