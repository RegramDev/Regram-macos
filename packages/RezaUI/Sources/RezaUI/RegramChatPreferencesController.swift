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

public func RegramChatPreferencesController(context: any AccountContextProtocol, peerId: PeerId? = nil, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let selectedValue = Atomic(value: peerId)
    let selected = ValuePromise<PeerId?>(peerId, ignoreRepeated: true)
    let selection = MetaDisposable()

    func currentPeerId() -> PeerId? {
        guard !context.isFrozen, context.peerId.toInt64() == accountId else { return nil }
        return selectedValue.with { $0 }
    }
    func saveCurrent(transform: (inout RGChatPreferences) -> Void) {
        guard let peerId = currentPeerId() else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var values = (try? JSONDecoder().decode([String: RGChatPreferences].self, from: Data(settings["chatPreferences"].string.utf8))) ?? [:]
            var value = settings.chatPreferences(accountId: accountId, peerId: peerId.toInt64())
            transform(&value)
            values[RGChatPreferences.key(accountId: accountId, peerId: peerId.toInt64())] = value.isEmpty ? nil : value
            if let data = try? JSONEncoder().encode(values), let text = String(data: data, encoding: .utf8) {
                settings["chatPreferences"] = .string(text)
            }
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(selected.get(), regramPreferenceChanges(accountId: accountId), appearanceSignal)
        |> mapToSignal { peerId, settings, _ in
            context.account.postbox.transaction { transaction -> (PeerId?, Peer?, RegramAccountSettings) in
                (peerId, peerId.flatMap { transaction.getPeer($0) }, settings)
            }
        }
        |> map { peerId, peer, settings -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
            let page = RegramLoomDeclarativePage()
            page.section(id: "selectChat", footer: regramString("ChatPreferences.Notice")) { rows in
                rows.append(page.linkRow(id: "chatPreferences.selectChat", title: peer?.displayTitle ?? regramString("ChatPreferences.SelectChat"), action: {
                    guard !context.isFrozen, context.peerId.toInt64() == accountId else { return }
                    selection.set((RegramUIHooks.shared.selectChat(context, currentPeerId()) |> deliverOnMainQueue).start(next: { nextPeerId in
                        guard !context.isFrozen, context.peerId.toInt64() == accountId else { return }
                        _ = selectedValue.swap(nextPeerId)
                        selected.set(nextPeerId)
                    }))
                }))
            }
            if let peerId {
                let preferences = settings.chatPreferences(accountId: accountId, peerId: peerId.toInt64())
                let formats: [(value: String?, title: String)] = [nil, "none", "bold", "italic", "underline", "strikethrough", "spoiler"].map { format in
                    (format, regramString(format.map { "OutgoingFormatting." + $0 } ?? "ChatPreferences.Inherit"))
                }
                let pangu: [(value: Bool?, title: String)] = [nil, true, false].map { choice in
                    (choice, regramString(choice.map { $0 ? "ChatPreferences.On" : "ChatPreferences.Off" } ?? "ChatPreferences.Inherit"))
                }
                page.section(id: "overrides") { rows in
                    rows.append(page.selectorRow(id: "chatPreferences.formatting", title: regramString("OutgoingFormatting.Title"), current: preferences.formatting, options: formats, onSelect: { format in
                        saveCurrent { $0.formatting = format }
                    }))
                    rows.append(page.selectorRow(id: "chatPreferences.panguSpacing", title: regramString("Pangu.Title"), current: preferences.panguSpacing, options: pangu, onSelect: { choice in
                        saveCurrent { $0.panguSpacing = choice }
                    }))
                    rows.append(page.actionRow(id: "chatPreferences.reset", title: regramString("ChatPreferences.Reset"), enabled: !preferences.isEmpty, action: {
                        saveCurrent { $0 = RGChatPreferences() }
                    }))
                }
                if peerId.namespace != Namespaces.Peer.SecretChat {
                    let rawPeerId = peerId.toInt64()
                    let targetLanguage = RegramOutgoingTranslationPolicy.language(settings: settings, accountId: accountId, peerId: rawPeerId)
                    let autoTranslate = RegramOutgoingTranslationPolicy.autoTranslateOnEnter(settings: settings, accountId: accountId, peerId: rawPeerId)
                    let locale = Locale(identifier: appCurrentLanguage.primaryLanguage.languageCode)
                    let languageLabel = targetLanguage.map { (locale.localizedString(forIdentifier: $0) ?? $0).capitalized } ?? regramString("ChatPreferences.Off")
                    let footerKey = (autoTranslate && targetLanguage == nil) ? "outgoingTranslation.autoSendNeedsLanguage" : "outgoingTranslation.autoSendOnEnterNotice"
                    page.section(id: "outgoingTranslation", footer: regramString(footerKey)) { rows in
                        rows.append(page.linkRow(id: "chatPreferences.outgoingLanguage", title: regramString("outgoingTranslation.title"), value: languageLabel, action: {
                            guard let current = currentPeerId() else { return }
                            context.bindings.rootNavigation().push(RegramOutgoingLanguageController(context: context, peerId: current))
                        }))
                        rows.append(page.toggleRow(id: "chatPreferences.autoTranslateOnEnter", title: regramString("outgoingTranslation.autoSendOnEnter"), on: autoTranslate, action: {
                            guard let current = currentPeerId() else { return }
                            let currentRawId = current.toInt64()
                            RegramPreferences.shared.update(accountId: accountId) { updated in
                                let enabled = RegramOutgoingTranslationPolicy.autoTranslateOnEnter(settings: updated, accountId: accountId, peerId: currentRawId)
                                RegramOutgoingTranslationPolicy.setAutoTranslateOnEnter(!enabled, settings: &updated, accountId: accountId, peerId: currentRawId)
                            }
                        }))
                    }
                }
                let revealed = RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: peerId.toInt64())
                page.section(id: "reveal", footer: regramString("ChatPreferences.Reveal.Notice")) { rows in
                    rows.append(page.actionRow(id: "chatPreferences.reveal", title: regramString(revealed ? "ChatPreferences.Reveal.End" : "ChatPreferences.Reveal"), action: {
                        guard let current = currentPeerId() else { return }
                        let isRevealed = RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: current.toInt64())
                        RegramTemporaryReveal.shared.setRevealed(!isRevealed, accountId: accountId, peerId: current.toInt64())
                    }))
                }
                if peerId.namespace == Namespaces.Peer.CloudGroup || peerId.namespace == Namespaces.Peer.CloudChannel {
                    page.section(id: "reSieve", footer: regramString("ReSieve.PerChat")) { rows in
                        rows.append(page.toggleRow(id: "chatPreferences.reSieve", title: regramString("ReSieve.Enable"), on: settings.reSieveEnabled(for: peerId.toInt64()), enabled: settings["reSieveEnabled"].bool, action: {
                            guard currentPeerId() == peerId else { return }
                            RegramPreferences.shared.update(accountId: accountId) { $0.toggleReSieve(for: peerId.toInt64()) }
                        }))
                        rows.append(page.toggleRow(id: "chatPreferences.reSieveRecording", title: regramString("AdSamples.PerChat.Recording"), on: settings.reSieveRecordingEnabled(accountId: accountId, peerId: peerId.toInt64()), enabled: settings["reSieveEnabled"].bool, action: {
                            saveCurrent { $0.adRecording = $0.adRecording == false ? nil : false }
                        }))
                    }
                }
            }
            return (page, page.buildState(focusItem: focusSetting))
        }
    return host.makeController(
        context: context,
        title: regramString("ChatPreferences.Title"),
        identifier: "regram.chatPreferences",
        state: signal,
        onDeinit: { selection.dispose() }
    )
}
