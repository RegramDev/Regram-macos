import AlertsUI
import Cocoa
import InputDataUI
import Localization
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public func RegramTranslationSettingsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let backend = settings["translationBackend"].string
        let backendOptions = ["default", "google", "yandex", "transmart", "llm", "system"].map { option in
            (value: option, title: regramString("Settings.Translation.Backend." + option))
        }
        let llmModel = settings["translationLLMModel"].string.trimmingCharacters(in: .whitespacesAndNewlines)
        let sttBackend = settings["transcriptionBackend"].string
        let notice = regramString("Common.NoTelegramPremiumNeeded").replacingOccurrences(of: "%@", with: "Telegram Premium")
        page.section(id: "translation_main", header: L.language.translateMessagesHeader, footer: notice) { rows in
            rows.append(page.selectorRow(id: "settings.translation.translationBackend", title: regramString("Settings.Translation.Backend"), current: backend, options: backendOptions, onSelect: { option in
                if option == "system" {
                    guard #available(macOS 15.0, *) else {
                        alert(for: context.window, info: regramString("translation.systemUnavailable"))
                        return
                    }
                }
                RegramPreferences.shared.update(accountId: accountId) { $0["translationBackend"] = .string(option) }
            }))
            rows.append(page.linkRow(id: "settings.translation.llmTranslationSettings", title: regramString("LLMTranslation.Title"), value: llmModel, action: {
                context.bindings.rootNavigation().push(RegramServiceController(context: context, purpose: .translation))
            }))
            rows.append(page.toggleRow(id: "settings.translation.quickTranslateButton", title: regramString("Settings.Translation.QuickTranslateButton"), on: settings["quickTranslateButton"].bool, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0["quickTranslateButton"] = .bool(!$0["quickTranslateButton"].bool) }
            }))
            rows.append(page.linkRow(id: "settings.translation.languageSettings", title: L.language.translateMessagesChannel, action: {
                RegramUIHooks.shared.openNativeSettings(context, "translation")
            }))
        }
        page.section(id: "translation_speech", header: regramString("Settings.Section.Speech"), footer: regramString("Settings.Editor.transcriptionSettings.Description")) { rows in
            rows.append(page.linkRow(id: "pro.translation.transcriptionSettings", title: regramString("RG.STTSettings"), value: regramString("Settings.Transcription.Backend." + sttBackend), action: {
                context.bindings.rootNavigation().push(RegramServiceController(context: context, purpose: .transcription))
            }))
        }
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(context: context, title: regramString("Settings.ProCategory.translation"), identifier: "regram.translation", state: signal)
}
