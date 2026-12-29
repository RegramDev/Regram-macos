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

private func regramCategoryController(context: any AccountContextProtocol, category: RegramCategory, focus: String?, initialPage: String?) -> ViewController {
    switch category {
    case .messages: return RegramMessagesSettingsController(context: context, initialTab: initialPage, focus: focus)
    case .input: return RegramInputSettingsController(context: context, focus: focus)
    case .translation: return RegramTranslationSettingsController(context: context, focusSetting: focus)
    case .appearance: return RegramAppearanceCategoryController(context: context, focusSetting: focus, page: initialPage)
    case .media: return RegramMediaSettingsController(context: context, initialTab: initialPage, focus: focus)
    case .privacy, .network, .tools, .notifications:
        return regramComposedSettingsController(context: context, category: category, focus: focus ?? (initialPage == "stories" ? "hideStories" : nil))
    }
}

public func RegramSettingsController(context: any AccountContextProtocol, page: String? = nil) -> ViewController {
    let parts = page?.split(separator: "/", maxSplits: 1).map(String.init) ?? []
    let rawPage = parts.first ?? "home"
    let rawFocus = parts.count > 1 ? parts[1] : nil
    let normalized = RegramSettingsRoute.normalized(page: rawPage, item: rawFocus)
    let route = normalized?.page ?? rawPage
    let focus: String? = normalized == nil ? rawFocus : normalized!.item
    let disclosures = ["messagesPage": "pro.messages", "inputPage": "pro.input", "networkPage": "pro.network", "translationPage": "pro.translation", "privacyPage": "pro.privacy", "mediaPage": "pro.media", "appearancePage": "pro.appearance", "notificationsPage": "pro.notifications", "toolsPage": "pro.tools", "messageActionsSettings": "settings.messageActions", "chatListSettings": "settings.chatList", "folderSettings": "settings.folders", "translationSettings": "settings.translation", "transcriptionSettings": "stt", "photoSettings": "settings.photos", "stickerSettings": "settings.stickers", "recordingSettings": "settings.recording", "mediaSettings": "settings.media", "appearanceSettings": "settings.appearance", "profileSettings": "settings.profiles", "storiesSettings": "settings.stories", "appSettings": "settings.app", "inputSettings": "settings.input", "transferSettings": "settings.transfer", "privacySettings": "settings.privacy", "bookmarks": "bookmarks", "inlineBotRules": "inlineBots", "groupProfileSettings": "groupProfile", "networkPolicy": "networkPolicy", "llmTranslationSettings": "llm", "bottomBarLayout": "bottomBar", "contextMenuOrder": "contextMenu", "linkPreviewSettings": "linkPreview", "appUpdate": "updates", "antiFeatures": "antiFeatures", "ghostMode": "ghostMode", "messageFilter": "messageFilter", "hiddenUsers": "hiddenUsers", "antiRevokeChats": "antiRevokeChats", "backup": "backup", "chatPreferences": "chatPreferences", "revokedMessages": "revokedMessages", "diagnostics": "diagnostics", "localGifts": "localGifts", "inactiveChats": "inactiveChats", "keywordMonitor": "keywordMonitor", "keywordMonitorHistory": "keywordMonitorHistory"]
    if route.hasPrefix("pro.") || route.hasPrefix("settings."), let focus, let target = disclosures[focus] {
        return RegramSettingsController(context: context, page: target)
    }
    if let category = RegramCategory(rawValue: route.hasPrefix("pro.") ? String(route.dropFirst(4)) : route) {
        return regramCategoryController(context: context, category: category, focus: focus, initialPage: nil)
    }
    if route.hasPrefix("settings.") {
        let initialPage = String(route.dropFirst(9))
        return regramCategoryController(context: context, category: RegramSettingsCatalog.category(for: route), focus: focus, initialPage: initialPage)
    }
    switch route {
    case "llm": return RegramServiceController(context: context, purpose: .translation, focusSetting: focus)
    case "stt": return RegramServiceController(context: context, purpose: .transcription, focusSetting: focus)
    case "inlineBots", "inlineRules": return RegramInlineRulesController(context: context, focusSetting: focus)
    case "contextMenu": return RegramContextMenuController(context: context)
    case "linkPreview": return RegramLinkPreviewSettingsController(context: context, focusSetting: focus)
    case "groupProfile": return RegramGroupProfileSettingsController(context: context, focusSetting: focus)
    case "bottomBar", "navigation": return RegramNavigationController(context: context, focusSetting: focus)
    case "networkPolicy": return focus == "test" ? RegramDNSController(context: context) : RegramNetworkPolicyController(context: context, focusSetting: focus)
    case "dns": return RegramDNSController(context: context, focusSetting: focus)
    case "diagnostics", "transferStats": return focus == "datacenters" ? RegramDatacenterController(context: context, focusSetting: "start") : RegramDiagnosticsController(context: context, focusSetting: focus)
    case "datacenters": return RegramDatacenterController(context: context, focusSetting: focus)
    case "antiFeatures": return RegramAntiFeaturesController(context: context, focusSetting: focus)
    case "ghostMode": return RegramGhostModeController(context: context, focusSetting: focus)
    case "revokedMarker": return RegramRevokedMarkerController(context: context, focusSetting: focus)
    case "messageFilter", "filters": return RegramFilterController(context: context, focusSetting: focus)
    case "hiddenUsers": return RegramHiddenPeersController(context: context, focusSetting: focus)
    case "antiRevokeChats": return RegramAntiRevokeChatsController(context: context, focusSetting: focus)
    case "revokedMessages": return RegramRetainedMessagesController(context: context, focusSetting: focus)
    case "chatPreferences": return RegramChatPreferencesController(context: context, focusSetting: focus)
    case "bookmarks": return RegramBookmarksController(context: context)
    case "inactiveChats": return RegramInactiveChatsController(context: context)
    case "keywordMonitor": return RegramKeywordMonitorController(context: context, focusSetting: focus)
    case "keywordMonitorHistory": return RegramKeywordMonitorHistoryController(context: context)
    case "updates": return RegramUIHooks.shared.makeUpdateController(context) ?? regramSettingsHomeController(context: context)
    case "recent": return RegramRecentChatsController(context: context)
    case "backup": return RegramSettingsBackupController(context: context, focusSetting: focus)
    case "localGifts": return RegramShowroomController(context: context, focusSetting: focus)
    case "startupFolder": return RegramMessagesSettingsController(context: context, initialTab: "folders", focus: "startupFolder")
    case "transcriptionTasks": return RegramTranscriptionTasksController(context: context, focusSetting: focus)
    case "webTranslation": return RegramWebTranslationURLController(context: context)
    default: return regramSettingsHomeController(context: context)
    }
}

private func regramSettingsHomeController(context: any AccountContextProtocol) -> ViewController {
    RegramHomeLoomController(context: context) { destination in
        if destination == "settings.appearance/appIcon" {
            RegramUIHooks.shared.openNativeSettings(context, "appIcon")
        } else {
            context.bindings.rootNavigation().push(RegramSettingsController(context: context, page: destination))
        }
    }
}

private func regramComposedSettingsController(context: any AccountContextProtocol, category: RegramCategory, focus: String?) -> ViewController {
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let historySignal: Signal<Void, NoError> = category == .tools ? Signal { subscriber in
        let token = NotificationCenter.default.addObserver(forName: RGKeywordMonitorHistory.didChange, object: nil, queue: nil) { notification in
            if notification.object as? Int64 == accountId { subscriber.putNext(()) }
        }
        subscriber.putNext(())
        return ActionDisposable { NotificationCenter.default.removeObserver(token) }
    } : .single(())
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), historySignal, appearanceSignal) |> map { settings, _, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let prefix = "pro." + category.rawValue + "."
        func toggle(_ key: String) {
            RegramPreferences.shared.update(accountId: accountId) { $0[key] = .bool(!$0[key].bool) }
        }
        func push(_ destination: String) {
            context.bindings.rootNavigation().push(RegramSettingsController(context: context, page: destination))
        }
        switch category {
        case .privacy:
            let enabledRules = settings.filterRules.filter(\.isEnabled).count
            let filterSummary: String
            if settings["reSieveEnabled"].bool && enabledRules > 0 {
                filterSummary = regramString("ReSieve.Title") + " · \(enabledRules)"
            } else if settings["reSieveEnabled"].bool {
                filterSummary = regramString("ReSieve.Title")
            } else if enabledRules > 0 {
                filterSummary = "\(enabledRules)"
            } else {
                filterSummary = regramString("ChatPreferences.Off")
            }
            let hiddenCount = settings["blockedPeerIds"].strings.count
            let antiActive = ["antiRevoke", "saveEditHistory", "antiAutoDelete", "antiSelfDestruct", "allowSavingProtectedContent", "allowDownloadingStories", "disableAllAds"].filter { settings[$0].bool }.count
            let antiRevokeChatsCount = settings["antiRevokePeerIds"].strings.count
            let ghostActive = ["ghostDontReadStories", "ghostDontSendOnline", "ghostDontSendTyping"].filter { settings[$0].bool }.count
            let privacyRows: [(String, String, String)] = [
                ("messageFilter", "MessageFilter.Title", filterSummary),
                ("hiddenUsers", "HiddenUsers.Title", hiddenCount > 0 ? "\(hiddenCount)" : ""),
                ("antiFeatures", "AntiFeatures.Header", antiActive > 0 ? "\(antiActive)/7" : regramString("ChatPreferences.Off")),
                ("antiRevokeChats", "AntiRevoke.Chats.Title", antiRevokeChatsCount > 0 ? "\(antiRevokeChatsCount)" : ""),
                ("revokedMessages", "Revoked.Title", ""),
                ("ghostMode", "Ghost.Header", ghostActive > 0 ? "\(ghostActive)/3" : regramString("ChatPreferences.Off"))
            ]
            page.section(id: "privacy_controls", header: regramString("Settings.Section.PrivacyControls")) { rows in
                for (key, title, summary) in privacyRows {
                    rows.append(page.linkRow(id: prefix + key, title: regramString(title), value: summary, action: { push(key) }))
                }
            }
            page.section(id: "privacy_display", header: regramString("Settings.Section.PrivacyDisplay"), footer: regramString("Settings.HidePhoneInSettingsUI.Notice")) { rows in
                rows.append(page.toggleRow(id: prefix + "hidePhoneInSettings", title: regramString("Settings.HidePhoneInSettingsUI"), on: settings["hidePhoneInSettings"].bool, action: { toggle("hidePhoneInSettings") }))
            }
            regramAppendStoriesSettings(to: page, context: context, settings: settings)
        case .network:
            let networkPolicy = RegramNetworkPolicy(settings: settings)
            page.section(id: "network_connection", header: regramString("Settings.Section.Connection")) { rows in
                rows.append(page.linkRow(id: prefix + "diagnostics", title: regramString("Diagnostics.Title"), action: { push("diagnostics") }))
                rows.append(page.linkRow(id: prefix + "networkPolicy", title: regramString("NetworkPolicy.Title"), value: regramString(networkPolicy.dnsMode.titleKey), action: { push("networkPolicy") }))
            }
            page.section(id: "network_speed", header: regramString("Diagnostics.Download"), footer: regramString("Settings.DownloadsBoost.Notice")) { rows in
                rows.append(page.toggleRow(id: prefix + "uploadSpeedBoost", title: regramString("Settings.UploadsBoost"), on: settings["uploadSpeedBoost"].bool, action: { toggle("uploadSpeedBoost") }))
                rows.append(page.toggleRow(id: prefix + "downloadSpeedBoost", title: regramString("Settings.DownloadsBoost"), on: settings["downloadSpeedBoost"].string != "none", action: {
                    RegramPreferences.shared.update(accountId: accountId) {
                        $0["downloadSpeedBoost"] = .string($0["downloadSpeedBoost"].string == "none" ? "medium" : "none")
                    }
                }))
            }
            page.section(id: "network_calls", header: regramString("navigation.calls"), footer: regramString("Common.KnowWhatYouDo")) { rows in
                rows.append(page.toggleRow(id: prefix + "enableVoipTcp", title: regramString("Settings.Calls.ForceTCP"), on: settings["enableVoipTcp"].bool, action: { toggle("enableVoipTcp") }))
            }
        case .tools:
            let keywordConfig = settings.keywordMonitorConfig
            let activeRuleCount = keywordConfig.activeRules.count
            let unreadMatches = RGKeywordMonitorHistory.shared.unreadCount(accountId: accountId)
            let keywordSummary: String
            if keywordConfig.enabled {
                let base = String(format: regramString("KeywordMonitor.Status.Summary"), activeRuleCount)
                keywordSummary = unreadMatches > 0 ? "\(base) · \(unreadMatches)" : base
            } else if unreadMatches > 0 {
                keywordSummary = String(format: regramString("KeywordMonitor.History.Unread"), unreadMatches)
            } else {
                keywordSummary = regramString("ChatPreferences.Off")
            }
            page.section(id: "tools_main", header: regramString("Settings.ProCategory.tools")) { rows in
                if RegramSettingsScope.includesUpdates {
                    rows.append(page.linkRow(id: prefix + "appUpdate", title: regramString("AppUpdate.Title"), action: { push("updates") }))
                }
                rows.append(page.linkRow(id: prefix + "keywordMonitor", title: regramString("KeywordMonitor.Title"), desc: regramString("KeywordMonitor.Description"), value: keywordSummary, valueColor: unreadMatches > 0 ? "accent" : "secondary", action: { push("keywordMonitor") }))
                rows.append(page.linkRow(id: prefix + "inactiveChats", title: regramString("InactiveChats.Title"), desc: regramString("InactiveChats.Description"), action: { push("inactiveChats") }))
                rows.append(page.linkRow(id: prefix + "backup", title: regramString("Backup.Title"), action: { push("backup") }))
            }
            let currentLimit = RegramAccountLimitPolicy.effectiveLimit(settings: settings)
            let limitOptions = RegramAccountLimitPolicy.allowedLimits.map { (value: $0, title: "\($0)") }
            page.section(id: "tools_accounts", footer: regramString("Settings.MaxAccountsLimit.Notice")) { rows in
                rows.append(page.selectorRow(id: prefix + "maxAccountsLimit", title: regramString("Settings.MaxAccountsLimit"), current: currentLimit, options: limitOptions, onSelect: { next in
                    RegramPreferences.shared.update(accountId: accountId) { $0["maxAccountsLimit"] = .integer(Int64(next)) }
                }))
            }
        case .notifications:
            break
        default:
            break
        }
        return (page, page.buildState(focusItem: focus))
    }
    return host.makeController(
        context: context,
        title: regramString("Settings.ProCategory." + category.rawValue),
        identifier: "regram.pro." + category.rawValue,
        state: signal
    )
}
