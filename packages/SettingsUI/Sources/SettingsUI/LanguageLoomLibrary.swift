import InAppSettings
import Localization
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import RegramServices

enum LanguageLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.language])
        let accountManager = context.sharedContext.accountManager
        let download = LanguagePackDownload()

        libraries.implementSource("language.list") { _, _, update in
            let list = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.LocalizationList())
            let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            let signal = combineLatest(list, baseAppSettings(accountManager: accountManager), appearanceSignal, peer, download.code.get())
            let disposable = (signal |> deliverOnMainQueue).start(next: { list, settings, appearance, peer, loading in
                update(record(list: list, settings: settings, language: appearance.language, isPremium: peer?._asPeer().isPremium ?? context.isPremium, loading: loading))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("language.change") { args, _ in
            let code = args[0].text
            guard code != appCurrentLanguage.primaryLanguage.languageCode else { return }
            download.apply(code, using: context.engine.localization.downloadAndApplyLocalization(accountManager: accountManager, languageCode: code))
        }
        libraries.implementAction("language.remove") { args, _ in
            _ = context.engine.localization.removeSavedLocalization(languageCode: args[0].text).start()
        }
        libraries.implementAction("language.toggleTranslateChats") { _, _ in
            _ = updateBaseAppSettingsInteractively(accountManager: accountManager, { settings in
                settings.withUpdatedTranslateChannels(!settings.translateChats)
            }).start()
        }
        libraries.implementAction("language.doNotTranslate") { args, _ in
            let code = RegramChatLanguagePolicy.targetCode(args[0].text)
            _ = updateBaseAppSettingsInteractively(accountManager: accountManager, { settings in
                var ignored = Set(settings.doNotTranslate.map(RegramChatLanguagePolicy.targetCode))
                if !ignored.insert(code).inserted {
                    ignored.remove(code)
                }
                return settings.withUpdatedDoNotTranslate(ignored)
            }).start()
        }
        return libraries
    }

    static func record(list: LocalizationListState, settings: BaseApplicationSettings, language: TelegramLocalization, isPremium: Bool, loading: String) -> Value {
        func packs(_ list: [LocalizationInfo]) -> Value {
            .list(list.map { pack in
                .record(["code": .string(pack.languageCode), "title": .string(pack.title), "localized": .string(pack.localizedTitle)])
            })
        }

        let interfaceLanguage = RegramChatLanguagePolicy.interfaceCode(primary: language.primaryLanguage.languageCode, base: language.baseLanguageCode)
        let ignoredLanguages = Array(Set(settings.doNotTranslate.map(RegramChatLanguagePolicy.targetCode))).sorted()

        return .record([
            "current": .string(language.primaryLanguage.languageCode),
            "baseLanguage": .string(interfaceLanguage),
            "loading": .string(loading),
            "saved": packs(list.availableSavedLocalizations),
            "official": packs(list.availableOfficialLocalizations),
            "translateChats": .bool(settings.translateChats),
            "premium": .bool(isPremium),
            "ignoredCodes": .list(ignoredLanguages.map(Value.string)),
            "translationLanguages": .list(SettingsHooks.shared.translateLanguages().map { language in
                .record([
                    "language": .string(language.language),
                    "codes": .list(language.code.map(Value.string)),
                    "localizationKey": .string(language.localizationKey),
                ])
            }),
        ])
    }
}

private final class LanguagePackDownload {
    let code = ValuePromise("", ignoreRepeated: true)
    private let disposable = MetaDisposable()

    func apply(_ languageCode: String, using signal: Signal<Void, DownloadAndApplyLocalizationError>) {
        disposable.set(nil)
        code.set(languageCode)
        disposable.set((signal |> deliverOnMainQueue).start(error: { [code] _ in
            code.set("")
        }, completed: { [code] in
            code.set("")
        }))
    }

    deinit {
        disposable.dispose()
    }
}
