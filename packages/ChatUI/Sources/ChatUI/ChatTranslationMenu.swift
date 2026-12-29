import Foundation
import FeatureNavigation
import TGUIKit
import TelegramCore
import Translate
import Localization
import TelegramTheme
import LocalAnimations
import RezaCore
import RezaServices
import InputDataUI

func chatTranslationMenuItem(chatInteraction: ChatInteraction) -> ContextMenuItem? {
    guard chatInteraction.presentation.peer?.restrictionText(chatInteraction.presentation.contentSettings) == nil,
          let translate = chatInteraction.presentation.translateState, translate.canTranslate else {
        return nil
    }
    let item = ContextMenuItem(L.voiceOver.commonTranslate, state: translate.translate ? .on : nil, itemImage: MenuAnimation.menu_translate.value)
    let menu = chatTranslationSettingsMenu(chatInteraction: chatInteraction, translate: translate)
    let title: String
    if translate.translate {
        title = L.chat.translateShowOriginal
    } else if let language = Translate.find(translate.to) {
        title = L.chat.translateTo(_NSLocalizedString(language.localizationKey))
    } else {
        title = L.voiceOver.commonTranslate
    }
    let toggle = ContextMenuItem(title, handler: { [weak chatInteraction] in
        chatInteraction?.toggleTranslate()
    }, itemImage: MenuAnimation.menu_translate.value)
    menu.items.insert(contentsOf: [toggle, ContextSeparatorItem()], at: 0)
    item.submenu = menu
    return item
}

func chatTranslationSettingsMenu(chatInteraction: ChatInteraction, translate: ChatPresentationInterfaceState.TranslateState) -> ContextMenu {
    let menu = ContextMenu(betterInside: true)
    var items: [ContextMenuItem] = []

    let hide = ContextMenuItem(L.chat.translateMenuHide, handler: { [weak chatInteraction] in
        chatInteraction?.hideTranslation()
    }, itemImage: MenuAnimation.menu_clear_history.value)

    if translate.paywall {
        menu.items = [hide]
        return menu
    }

    let other = ContextMenuItem(L.chat.translateMenuTo, itemImage: MenuAnimation.menu_translate.value)

    var codes = Translate.codes.sorted(by: { lhs, rhs in
        let lhsSelected = lhs.code.contains(translate.to)
        let rhsSelected = rhs.code.contains(translate.to)
        if lhsSelected && !rhsSelected {
            return true
        } else if !lhsSelected && rhsSelected {
            return false
        } else {
            return lhs.language < rhs.language
        }
    })

    let appearance = appAppearance
    let languageCode = RegramChatLanguagePolicy.interfaceCode(primary: appearance.language.primaryLanguage.languageCode, base: appearance.languageCode)
    let codeIndex = codes.firstIndex(where: {
        $0.code.contains(languageCode)
    })
    if let codeIndex = codeIndex {
        codes.move(at: codeIndex, to: 0)
    }

    let submenu = ContextMenu(betterInside: true)

    for code in codes {
        submenu.addItem(ContextMenuItem(code.language, handler: { [weak chatInteraction] in
            if let first = code.code.first {
                chatInteraction?.translateTo(first)
            }
        }, itemImage: code.code.contains(translate.to) ? MenuAnimation.menu_check_selected.value : nil))
    }
    other.submenu = submenu

    items.append(other)

    let toneItem = ContextMenuItem(L.chatHeader.tone, itemImage: MenuAnimation.menu_tune_fork.value)
    let toneSubmenu = ContextMenu()
    let toneNames: [(TranslationTone, String)] = [
        (.formal, L.chatHeader.toneFormal),
        (.neutral, L.chatHeader.toneNeutral),
        (.casual, L.chatHeader.toneCasual)
    ]
    for (tone, name) in toneNames {
        toneSubmenu.addItem(ContextMenuItem(name, handler: { [weak chatInteraction] in
            chatInteraction?.setTranslateTone(tone)
        }, state: translate.tone == tone ? .on : nil))
    }
    toneItem.submenu = toneSubmenu
    items.append(toneItem)

    if let from = translate.from, let language = Translate.find(from) {
        items.append(ContextMenuItem(L.chat.translateMenuDoNotTranslate(_NSLocalizedString(language.localizationKey)), handler: { [weak chatInteraction] in
            chatInteraction?.doNotTranslate(from)
        }, itemImage: MenuAnimation.menu_restrict.value))
    }

    items.append(hide)

    items.append(ContextSeparatorItem())

    let context = chatInteraction.interactionContext
    let provider = RegramPreferences.shared.settings(accountId: context.peerId.toInt64())["translationBackend"].string
    let language = appCurrentLanguage.primaryLanguage.languageCode
    let providerTitle = regramLocalizedString("Settings.Translation.Backend", languageCode: language) + ": " + regramLocalizedString("Settings.Translation.Backend." + provider, languageCode: language)
    let item = ContextMenuItem(providerTitle, handler: { [weak chatInteraction] in
        guard let context = chatInteraction?.interactionContext else { return }
        if let controller = FeatureNavigationHooks.shared.makeRegramController(context, "settings.translation/translationBackend") {
            context.bindings.rootNavigation().push(controller)
        }
    }, itemImage: MenuAnimation.menu_translate.value, removeTail: false, overrideWidth: 200)

    items.append(item)

    menu.items = items

    return menu

}

func chatOutgoingTranslationMenuItem(chatInteraction: ChatInteraction) -> ContextMenuItem? {
    guard let peer = chatInteraction.presentation.peer,
          !peer.isSecretChat,
          peer.restrictionText(chatInteraction.presentation.contentSettings) == nil,
          !chatInteraction.isLogInteraction,
          chatInteraction.mode.customChatContents == nil,
          chatInteraction.mode == .history || chatInteraction.mode.isThreadMode || chatInteraction.mode.isTopicMode else {
        return nil
    }
    let context = chatInteraction.interactionContext
    let accountId = context.peerId.toInt64()
    let rawPeerId = peer.id.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let languageCode = appCurrentLanguage.primaryLanguage.languageCode
    let target = RegramOutgoingTranslationPolicy.language(settings: settings, accountId: accountId, peerId: rawPeerId)
    let autoSendOnEnter = RegramOutgoingTranslationPolicy.autoTranslateOnEnter(settings: settings, accountId: accountId, peerId: rawPeerId)
    let languageName = target.map { (Locale(identifier: languageCode).localizedString(forIdentifier: $0) ?? $0).capitalized }
    let openLanguagePicker = {
        if let controller = FeatureNavigationHooks.shared.makeRegramController(context, "outgoingTranslation/" + String(rawPeerId)) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    let submenu = ContextMenu(betterInside: true)
    submenu.addItem(ContextMenuItem(regramLocalizedString("outgoingTranslation.autoSendOnEnter", languageCode: languageCode), handler: {
        let nextEnabled = !autoSendOnEnter
        RegramPreferences.shared.update(accountId: accountId) { updated in
            RegramOutgoingTranslationPolicy.setAutoTranslateOnEnter(nextEnabled, settings: &updated, accountId: accountId, peerId: rawPeerId)
        }
        if nextEnabled, target == nil {
            openLanguagePicker()
        }
    }, state: autoSendOnEnter ? .on : nil, itemImage: MenuAnimation.menu_translate.value))
    let changeTitle = languageName.map {
        regramLocalizedString("outgoingTranslation.changeLanguage", languageCode: languageCode) + " (\($0))"
    } ?? regramLocalizedString("outgoingTranslation.changeLanguage", languageCode: languageCode)
    submenu.addItem(ContextMenuItem(changeTitle, handler: openLanguagePicker, itemImage: MenuAnimation.menu_translate.value))
    let title = regramLocalizedString("outgoingTranslation.title", languageCode: languageCode)
    let item = ContextMenuItem(title, state: autoSendOnEnter ? .on : nil, itemImage: MenuAnimation.menu_translate.value)
    item.submenu = submenu
    return item
}
