import AlertsUI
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

public func RegramPeerProSettingsController(context: any AccountContextProtocol, peerId: PeerId) -> ViewController {
    let accountId = context.peerId.toInt64()
    let rawPeerId = peerId.toInt64()
    let peerIdString = String(rawPeerId)

    func toggleStringList(_ key: String) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var ids = settings[key].strings
            if key == "blockedPeerIds" {
                let exists = ids.contains { RegramPeerId.parseStoredBlockedId($0) == rawPeerId }
                if exists {
                    ids.removeAll { RegramPeerId.parseStoredBlockedId($0) == rawPeerId }
                } else {
                    ids.append(peerIdString)
                }
            } else if ids.contains(peerIdString) {
                ids.removeAll { $0 == peerIdString }
            } else {
                ids.append(peerIdString)
            }
            settings[key] = .strings(ids)
        }
    }

    func setExempt(_ exempt: Bool) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var reSieveDisabled = settings["reSieveDisabledPeerIds"].strings
            var filterDisabled = settings["messageFilterDisabledPeerIds"].strings
            if exempt {
                if !reSieveDisabled.contains(peerIdString) { reSieveDisabled.append(peerIdString) }
                if !filterDisabled.contains(peerIdString) { filterDisabled.append(peerIdString) }
                settings.updateChatPreferences(accountId: accountId, peerId: rawPeerId) { $0.adRecording = false }
            } else {
                reSieveDisabled.removeAll { $0 == peerIdString }
                filterDisabled.removeAll { $0 == peerIdString }
                settings.updateChatPreferences(accountId: accountId, peerId: rawPeerId) { $0.adRecording = nil }
            }
            settings["reSieveDisabledPeerIds"] = .strings(reSieveDisabled)
            settings["messageFilterDisabledPeerIds"] = .strings(filterDisabled)
        }
    }

    let host = RegramLoomPageControllerHost()
    let peerSignal = context.account.postbox.transaction { $0.getPeer(peerId) }
    let signal = combineLatest(peerSignal, regramPreferenceChanges(accountId: accountId), appearanceSignal)
        |> map { peer, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
            let page = RegramLoomDeclarativePage()
            let isGroupOrChannel = peer is TelegramGroup || peer is TelegramChannel
            let localBlocked = settings["blockedPeerIds"].strings.contains { RegramPeerId.parseStoredBlockedId($0) == rawPeerId }
            let filterEnabled = !settings["messageFilterDisabledPeerIds"].strings.contains(peerIdString)
            let reSieveGlobal = settings["reSieveEnabled"].bool
            let reSieveEnabled = settings.reSieveEnabled(for: rawPeerId)
            let recordingEnabled = settings.reSieveRecordingEnabled(accountId: accountId, peerId: rawPeerId)
            let antiRevokeGlobal = settings["antiRevoke"].bool
            let antiRevokeChat = settings["antiRevokePeerIds"].strings.contains(peerIdString)
            let isExempt = !filterEnabled && (!reSieveGlobal || !reSieveEnabled) && !recordingEnabled

            if isGroupOrChannel {
                let remark = RGGroupRemarks.shared.name(accountId: accountId, peerId: rawPeerId) ?? regramString("GroupRemark.NotSet")
                page.section(id: "remark") { rows in
                    rows.append(page.linkRow(id: "peerPro.remark", title: regramString("GroupRemark.Title"), value: remark, action: {
                        context.bindings.rootNavigation().push(RegramGroupRemarkController(context: context, peerId: peerId))
                    }))
                }
            }

            page.section(id: "filtering", footer: regramString(isGroupOrChannel ? "AdSamples.PerChat.RecordingNotice" : "MessageFilter.PerChat.Notice")) { rows in
                if isGroupOrChannel {
                    rows.append(page.toggleRow(id: "peerPro.exempt", title: regramString("Profile.RezaPro.ExemptChat"), on: isExempt, action: {
                        setExempt(!isExempt)
                    }))
                }
                rows.append(page.toggleRow(id: "peerPro.filter", title: regramString("MessageFilter.PerChat.Title"), on: filterEnabled, action: {
                    toggleStringList("messageFilterDisabledPeerIds")
                }))
                if isGroupOrChannel {
                    rows.append(page.toggleRow(id: "peerPro.reSieve", title: regramString("ReSieve.Enable"), on: reSieveEnabled, enabled: reSieveGlobal, action: {
                        RegramPreferences.shared.update(accountId: accountId) { $0.toggleReSieve(for: rawPeerId) }
                    }))
                    rows.append(page.toggleRow(id: "peerPro.reSieveRecording", title: regramString("AdSamples.PerChat.Recording"), on: recordingEnabled, enabled: reSieveGlobal, action: {
                        RegramPreferences.shared.update(accountId: accountId) {
                            $0.updateChatPreferences(accountId: accountId, peerId: rawPeerId) {
                                $0.adRecording = $0.adRecording == false ? nil : false
                            }
                        }
                    }))
                    if #available(macOS 12, *) {
                        rows.append(page.linkRow(id: "peerPro.reSieveRecords", title: regramString("AdSamples.PerChat.Records"), action: {
                            context.bindings.rootNavigation().push(RegramAdSamplesController(context: context, peerId: peerId))
                        }))
                    }
                }
            }

            page.section(id: "privacy", footer: regramString("BlockUser.Notice")) { rows in
                rows.append(page.toggleRow(id: "peerPro.block", title: regramString("BlockUser.Block"), on: localBlocked, action: {
                    toggleStringList("blockedPeerIds")
                }))
            }

            page.section(id: "antiRevoke", footer: regramString(antiRevokeGlobal ? "AntiRevoke.PerChat.AllChats" : "AntiRevoke.PerChat.Notice")) { rows in
                rows.append(page.toggleRow(id: "peerPro.antiRevoke", title: regramString("AntiRevoke.PerChat.Title"), on: antiRevokeGlobal || antiRevokeChat, enabled: !antiRevokeGlobal, action: {
                    guard !antiRevokeGlobal else { return }
                    toggleStringList("antiRevokePeerIds")
                }))
            }

            if isGroupOrChannel {
                let keywordMuted = settings[RGKeywordMonitorSettings.excludedPeerIdsKey].strings.contains(peerIdString)
                page.section(id: "keywordMonitor", footer: regramString("KeywordMonitor.PerChat.Notice")) { rows in
                    rows.append(page.toggleRow(id: "peerPro.keywordMonitorExclude", title: regramString("KeywordMonitor.PerChat.Exclude"), on: keywordMuted, action: {
                        toggleStringList(RGKeywordMonitorSettings.excludedPeerIdsKey)
                    }))
                }
            }

            let preferences = settings.chatPreferences(accountId: accountId, peerId: rawPeerId)
            let chatPrefSummary = preferences.formatting != nil || preferences.panguSpacing != nil ? regramString("ChatPreferences.On") : ""
            page.section(id: "input") { rows in
                rows.append(page.linkRow(id: "peerPro.chatPreferences", title: regramString("ChatPreferences.Title"), value: chatPrefSummary, action: {
                    context.bindings.rootNavigation().push(RegramChatPreferencesController(context: context, peerId: peerId))
                }))
            }

            if peerId.namespace != Namespaces.Peer.SecretChat {
                let targetLanguage = RegramOutgoingTranslationPolicy.language(settings: settings, accountId: accountId, peerId: rawPeerId)
                let autoTranslate = RegramOutgoingTranslationPolicy.autoTranslateOnEnter(settings: settings, accountId: accountId, peerId: rawPeerId)
                let locale = Locale(identifier: appCurrentLanguage.primaryLanguage.languageCode)
                let languageLabel = targetLanguage.map { (locale.localizedString(forIdentifier: $0) ?? $0).capitalized } ?? regramString("ChatPreferences.Off")
                let footerKey = (autoTranslate && targetLanguage == nil) ? "outgoingTranslation.autoSendNeedsLanguage" : "outgoingTranslation.autoSendOnEnterNotice"
                page.section(id: "outgoingTranslation", footer: regramString(footerKey)) { rows in
                    rows.append(page.linkRow(id: "peerPro.outgoingLanguage", title: regramString("outgoingTranslation.title"), value: languageLabel, action: {
                        context.bindings.rootNavigation().push(RegramOutgoingLanguageController(context: context, peerId: peerId))
                    }))
                    rows.append(page.toggleRow(id: "peerPro.autoTranslateOnEnter", title: regramString("outgoingTranslation.autoSendOnEnter"), on: autoTranslate, action: {
                        RegramPreferences.shared.update(accountId: accountId) { updated in
                            let current = RegramOutgoingTranslationPolicy.autoTranslateOnEnter(settings: updated, accountId: accountId, peerId: rawPeerId)
                            RegramOutgoingTranslationPolicy.setAutoTranslateOnEnter(!current, settings: &updated, accountId: accountId, peerId: rawPeerId)
                        }
                    }))
                }
            }

            return (page, page.buildState())
        }

    return host.makeController(
        context: context,
        title: regramString("Profile.RezaPro.Title"),
        identifier: "regram.peerPro",
        state: signal
    )
}
