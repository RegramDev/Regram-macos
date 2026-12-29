import Cocoa
import InputDataUI
import Localization
import Postbox
import RezaCore
import RezaServices
import RezaSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public func RegramOutgoingLanguageController(context: any AccountContextProtocol, peerId: PeerId, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let rawPeerId = peerId.toInt64()
    let key = RegramOutgoingTranslationPolicy.key(accountId: accountId, peerId: rawPeerId)
    let queryPromise = ValuePromise("", ignoreRepeated: true)
    let popular = ["en", "ar", "zh", "fr", "de", "it", "ja", "ko", "pt", "ru", "es", "uk"]
    let supported = ["af", "sq", "am", "ar", "hy", "az", "eu", "be", "bn", "bs", "bg", "ca", "ceb", "zh", "co", "hr", "cs", "da", "nl", "en", "eo", "et", "fi", "fr", "fy", "gl", "ka", "de", "el", "gu", "ht", "ha", "haw", "he", "hi", "hmn", "hu", "is", "ig", "id", "ga", "it", "ja", "jv", "kn", "kk", "km", "rw", "ko", "ku", "ky", "lo", "lv", "lt", "lb", "mk", "mg", "ms", "ml", "mt", "mi", "mr", "mn", "my", "ne", "no", "ny", "or", "ps", "fa", "pl", "pt", "pa", "ro", "ru", "sm", "gd", "sr", "st", "sn", "sd", "si", "sk", "sl", "so", "es", "su", "sw", "sv", "tl", "tg", "ta", "tt", "te", "th", "tr", "tk", "uk", "ur", "ug", "uz", "vi", "cy", "xh", "yi", "yo", "zu"]
    let english = Locale(identifier: "en")
    let locale = Locale(identifier: appCurrentLanguage.primaryLanguage.languageCode)

    func select(_ language: String) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var values: [String: String] = [:]
            if case let .dictionary(current) = settings["outgoingLanguageTranslation"] { values = current }
            values[key] = language
            settings["outgoingLanguageTranslation"] = .dictionary(values)
        }
        context.bindings.rootNavigation().back()
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(queryPromise.get(), regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { query, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let selected: String?
        if case let .dictionary(values) = settings["outgoingLanguageTranslation"] { selected = values[key] } else { selected = nil }
        let effectiveLanguage = RegramOutgoingTranslationPolicy.language(settings: settings, accountId: accountId, peerId: rawPeerId)
        let autoSendOnEnter = RegramOutgoingTranslationPolicy.autoTranslateOnEnter(settings: settings, accountId: accountId, peerId: rawPeerId)
        var visited = Set<String>()
        let languages = ((selected.flatMap { $0 == "off" ? nil : [$0] } ?? []) + popular + supported + ["zh-hans", "zh-hant"]).compactMap { code -> (String, String, String)? in
            guard visited.insert(code).inserted, let title = english.localizedString(forLanguageCode: code) else { return nil }
            var subtitle = Locale(identifier: code).localizedString(forLanguageCode: code) ?? title
            if code == "zh-hans" || code == "zh-hant" { subtitle += " " + code }
            return (code, (locale.localizedString(forLanguageCode: code) ?? title).capitalized, subtitle.capitalized)
        }
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty && peerId.namespace != Namespaces.Peer.SecretChat {
            let footerKey = (autoSendOnEnter && effectiveLanguage == nil) ? "outgoingTranslation.autoSendNeedsLanguage" : "outgoingTranslation.autoSendOnEnterNotice"
            page.section(id: "autoTranslate", footer: regramString(footerKey)) { rows in
                rows.append(page.toggleRow(id: "outgoingTranslation.autoSendOnEnter", title: regramString("outgoingTranslation.autoSendOnEnter"), on: autoSendOnEnter, action: {
                    RegramPreferences.shared.update(accountId: accountId) { updated in
                        let current = RegramOutgoingTranslationPolicy.autoTranslateOnEnter(settings: updated, accountId: accountId, peerId: rawPeerId)
                        RegramOutgoingTranslationPolicy.setAutoTranslateOnEnter(!current, settings: &updated, accountId: accountId, peerId: rawPeerId)
                    }
                }))
            }
        }
        let offTitle = regramString("ChatPreferences.Off")
        let showOff = value.isEmpty || offTitle.range(of: value, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
        if showOff {
            page.section(id: "off") { rows in
                rows.append(page.checkRow(id: "outgoingTranslation.off", title: offTitle, on: selected == nil || selected == "off", action: { select("off") }))
            }
        }
        let visible = languages.filter { value.isEmpty || [$0.0, $0.1, $0.2].contains { $0.range(of: value, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil } }
        if !visible.isEmpty {
            page.section(id: "languages") { rows in
                for language in visible {
                    rows.append(page.checkRow(id: "outgoingTranslation." + language.0, title: language.1, desc: language.2, on: selected == language.0, action: {
                        let code = language.0 == "nb" ? "no" : language.0.lowercased() == "pt-br" ? "pt" : language.0
                        select(code)
                    }))
                }
            }
        } else if !showOff {
            page.section(id: "empty") { rows in
                rows.append(page.emptyRow(id: "outgoingTranslation.empty", title: regramString("Settings.Search.NoResults")))
            }
        }
        return (page, page.buildState(showSearch: true, searchPlaceholder: regramString("Settings.Search.Placeholder"), focusItem: focusSetting))
    }
    return host.makeController(
        context: context,
        title: regramString("outgoingTranslation.changeLanguage"),
        identifier: "regram.outgoingTranslation",
        state: signal,
        onSearch: { queryPromise.set($0) }
    )
}
