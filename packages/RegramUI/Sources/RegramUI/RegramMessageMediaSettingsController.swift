import Cocoa
import InAppSettings
import InputDataUI
import Localization
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

private enum RegramParityRow {
    case header(String)
    case notice(String)
    case toggle(String, String, inverted: Bool)
    case picker(String, String)
    case slider(String)
    case action(String, String)
}

private extension RegramParityRow {
    var controlKey: String? {
        switch self {
        case let .toggle(key, _, _), let .picker(key, _), let .slider(key), let .action(key, _): return key
        default: return nil
        }
    }
}

private struct RegramMessageMediaState: Equatable {
    var settings: RegramAccountSettings
    var tab: String
    var folders: [ChatListFilter] = []
    var sendWithReturn = FastSettings.sendingType == .enter
    var sendsLargePhotos = FastSettings.sendLargePhotos
}

private func regramParityText(_ key: String) -> String {
    if key.hasPrefix("setting.") || ["Media.ClipboardOriginalImages", "Media.ClipboardOriginalImages.Notice", "Bookmarks.Title"].contains(key) {
        return regramString(key)
    }
    let text = regramString("ios." + key)
    let argument: String
    switch key {
    case "Settings.Folders.AllChatsHidden": argument = regramString("ios.Native.AllChats")
    case "Settings.SendAsButton": argument = L.chat.sendAsHeader
    default: argument = "Telegram Premium"
    }
    return text.replacingOccurrences(of: "%1$@", with: argument).replacingOccurrences(of: "%@", with: argument)
}

private func regramParityRows(_ page: String) -> [RegramParityRow] {
    switch page {
    case "messageActions": return [
        .header("DoubleTap.Action"),
        .picker("messageDoubleTapAction", "DoubleTap.Action"),
        .picker("messageDoubleTapActionWithoutEditPermission", "setting.messageDoubleTapActionWithoutEditPermission"),
        .header("Settings.ContextMenu"),
        .action("contextMenuOrder", "Settings.ContextMenu.Customize"),
        .notice("Settings.ContextMenu.Notice"),
        .header("Settings.Category.messageActions"),
        .toggle("alignOwnMessagesLeft", "setting.alignOwnMessagesLeft", inverted: false),
        .notice("setting.alignOwnMessagesLeft.notice"),
        .toggle("messageBookmarksEnabled", "Bookmarks.Title", inverted: false),
        .toggle("hideChannelBottomButton", "Settings.showChannelBottomButton", inverted: true),
        .toggle("wideChannelPosts", "Settings.wideChannelPosts", inverted: false),
        .toggle("secondsInMessages", "Settings.secondsInMessages", inverted: false),
        .toggle("showMessageId", "Settings.ShowMessageId", inverted: false),
        .toggle("automaticallyRevealSpoilers", "Settings.AutomaticallyRevealSpoilers", inverted: false),
        .notice("Settings.AutomaticallyRevealSpoilers.Notice"),
        .toggle("showForwardedMessageDate", "Settings.ShowForwardedMessageDate", inverted: false),
        .toggle("hideReactions", "Settings.HideReactions", inverted: false),
        .toggle("features.confirmUnpin", "features.ConfirmUnpin", inverted: false),
        .toggle("features.stayAtLatestMessageAfterRefresh", "features.StayAtLatestMessageAfterRefresh", inverted: false),
        .action("inlineBotRules", "features.InlineBots.Title")
    ]
    case "chatList": return [
        .header("Settings.ChatList.Header"),
        .toggle("compactChatList", "Settings.CompactChatList", inverted: false),
        .picker("chatListLines", "Settings.ChatList.Lines"),
        .toggle("hideChatListSeparators", "Settings.ChatList.HideSeparators", inverted: false),
        .toggle("unlimitedPinnedChats", "Settings.UnlimitedPinnedChats", inverted: false),
        .notice("Settings.UnlimitedPinnedChats.Notice"),
        .toggle("features.hideSavedAndArchivedMessagesInList", "features.HideSavedAndArchivedMessagesInList", inverted: false),
        .toggle("features.hidePrivateChatActivities", "features.HidePrivateChatActivities", inverted: false),
        .notice("features.HidePrivateChatActivities.Notice"),
        .toggle("features.keepNewChatsVisibleAtTop", "features.KeepNewChatsVisibleAtTop", inverted: false),
        .picker("features.chatListSwipeAction", "features.ChatListSwipeAction"),
        .picker("features.communityAvatarTapAction", "features.CommunityAvatarTapAction")
    ]
    case "folders": return [
        .header("Settings.ChatFolders"),
        .toggle("native.foldersAtBottom", "Settings.Folders.BottomTab", inverted: false),
        .toggle("allChatsHidden", "Settings.Folders.AllChatsHidden", inverted: false),
        .toggle("compactFolderNames", "Settings.Folders.CompactNames", inverted: false),
        .picker("features.chatListStartupFolderMode", "features.ChatListStartupFolder"),
        .notice("Settings.Folders.RememberLast.Notice"),
        .toggle("chooseFolderAfterJoining", "JoinFolder.Setting", inverted: false),
        .notice("JoinFolder.Setting.Notice"),
        .toggle("features.showFoldersInShareSheet", "features.ShowFoldersInShareSheet", inverted: false),
        .toggle("features.hideFolderUnreadCount", "features.HideFolderUnreadCount", inverted: false),
        .toggle("features.showArchiveInFolders", "features.ShowArchiveInFolders", inverted: false)
    ]
    case "input": return [
        .header("Settings.Section.Sending"),
        .toggle("hideRecordingButton", "Settings.RecordingButton", inverted: true),
        .toggle("disableSendAsButton", "Settings.SendAsButton", inverted: true),
        .toggle("sendWithReturnKey", "Settings.SendWithReturnKey", inverted: false)
    ]
    case "media": return [
        .header("Settings.Section.Playback"),
        .picker("defaultVideoQuality", "Settings.DefaultVideoQuality"),
        .toggle("showMediaMetadata", "MediaMetadata.Setting", inverted: false),
        .notice("MediaMetadata.Setting.Notice")
    ]
    case "photos": return [
        .slider("outgoingPhotoQuality"),
        .notice("Settings.Photo.Quality.Notice"),
        .header("Settings.Section.Sending"),
        .toggle("sendLargePhotos", "Settings.Photo.SendLarge", inverted: false),
        .notice("Settings.Photo.SendLarge.Notice"),
        .toggle("clipboardOriginalImages", "Media.ClipboardOriginalImages", inverted: false),
        .notice("Media.ClipboardOriginalImages.Notice")
    ]
    case "stickers": return [
        .slider("stickerSize"),
        .header("Native.Stickers"),
        .toggle("stickerTimestamp", "Settings.Stickers.Timestamp", inverted: false),
        .picker("recentStickerLimit", "Settings.Stickers.RecentLimit"),
        .toggle("forceEmojiTab", "Settings.ForceEmojiTab", inverted: false),
        .toggle("defaultEmojisFirst", "Settings.DefaultEmojisFirst", inverted: false),
        .notice("Settings.DefaultEmojisFirst.Notice")
    ]
    case "recording": return [
        .header("Native.VoiceMessages"),
        .toggle("forceBuiltInMic", "Settings.forceBuiltInMic", inverted: false),
        .notice("Settings.forceBuiltInMic.Notice")
    ]
    default: return []
    }
}

private func regramParitySupplement(_ page: String) -> [RegramParityRow] {
    switch page {
    case "input": return [
        .header("Settings.Section.Composer"),
        .toggle("mentionAsUserIdLink", "Mention.UserIdLink", inverted: false),
        .notice("Mention.UserIdLink.Notice"),
        .picker("defaultOutgoingFormatting", "OutgoingFormatting.Title"),
        .notice("OutgoingFormatting.Notice"),
        .action("chatPreferences", "ChatPreferences.Title")
    ]
    case "pangu": return [
        .header("Pangu.Title"),
        .toggle("features.enablePanguOnReceiving", "features.PanguOnReceiving", inverted: false),
        .toggle("panguSpacing", "features.PanguOnSending", inverted: false),
        .toggle("features.enablePanguOnEditing", "features.PanguOnEditing", inverted: false),
        .notice("features.PanguInfo")
    ]
    case "media": return [
        .header("Settings.Section.Links"),
        .toggle("disableLinkPreview", "LinkPreview.Disable", inverted: false),
        .notice("LinkPreview.Disable.Notice"),
        .action("linkPreviewSettings", "LinkPreview.Repair")
    ]
    default: return []
    }
}

private func regramParityValueTitle(_ key: String, _ value: RegramValue) -> String {
    if key == "recentStickerLimit" { return String(value.integer) }
    let prefix: String
    switch key {
    case "messageDoubleTapAction", "messageDoubleTapActionWithoutEditPermission": prefix = "DoubleTap.Action."
    case "defaultOutgoingFormatting": prefix = "OutgoingFormatting."
    case "defaultVideoQuality": prefix = "Settings.DefaultVideoQuality."
    case "chatListLines": prefix = "Settings.ChatList.Lines."
    case "features.chatListSwipeAction": prefix = "features.ChatListSwipeAction."
    case "features.chatListFolderTabDisplayMode": prefix = "features.ChatListFolderTabDisplayMode."
    case "features.communityAvatarTapAction": prefix = "features.CommunityAvatarTapAction."
    case "allChatsTitleLengthOverride": prefix = "Settings.Folders.AllChatsTitle."
    default: prefix = key + "."
    }
    return regramParityText(prefix + value.string)
}

private func regramMessageMediaController(context: any AccountContextProtocol, category: String, initialTab: String?, focus: String?) -> ViewController {
    let accountId = context.peerId.toInt64()
    let tabs = category == "messages" ? ["messageActions", "chatList", "folders"] : category == "media" ? ["media", "photos", "stickers", "recording"] : ["input"]
    let resolvedFocus = focus.map { value -> String in
        if value == "startupFolder" { return "features.chatListStartupFolderMode" }
        if RegramSetting.byKey[value] == nil, RegramSetting.byKey["features." + value] != nil { return "features." + value }
        if RegramSetting.byKey[value] == nil, RegramSetting.byKey["native." + value] != nil { return "native." + value }
        return value
    }
    let focusTab = resolvedFocus.flatMap { target in tabs.first(where: { tab in regramParityRows(tab).contains(where: { $0.controlKey == target }) }) }
    let selected = initialTab.flatMap { tabs.contains($0) ? $0 : nil } ?? focusTab ?? tabs[0]
    let initial = RegramMessageMediaState(settings: RegramPreferences.shared.settings(accountId: accountId), tab: selected)
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let disposables = DisposableSet()
    func update(_ transform: (inout RegramMessageMediaState) -> Void) {
        promise.set(stateBox.modify { value in var copy = value; transform(&copy); return copy })
    }
    func setSetting(_ key: String, _ value: RegramValue) {
        RegramPreferences.shared.update(accountId: accountId) {
            $0[key] = value
            if key == "features.startupFolders" { $0["features.chatListStartupFolderMode"] = .string("specific") }
        }
    }
    func toggleSetting(_ key: String) {
        if key == "sendWithReturnKey" {
            let sendWithReturn = FastSettings.sendingType != .enter
            FastSettings.changeSendingType(sendWithReturn ? .enter : .cmdEnter)
            update { $0.sendWithReturn = sendWithReturn }
            return
        }
        if key == "sendLargePhotos" {
            let sendsLargePhotos = !FastSettings.sendLargePhotos
            FastSettings.sendLargePhotos(sendsLargePhotos)
            update { $0.sendsLargePhotos = sendsLargePhotos }
            return
        }
        RegramPreferences.shared.update(accountId: accountId) { $0[key] = .bool(!$0[key].bool) }
    }
    func openSubpage(_ id: String) {
        let controller: ViewController?
        switch id {
        case "chatPreferences": controller = RegramChatPreferencesController(context: context)
        case "contextMenuOrder": controller = RegramContextMenuController(context: context)
        case "inlineBotRules": controller = RegramInlineRulesController(context: context)
        case "linkPreviewSettings": controller = RegramLinkPreviewSettingsController(context: context)
        default: controller = nil
        }
        if let controller { context.bindings.rootNavigation().push(controller) }
    }

    disposables.add(regramPreferenceChanges(accountId: accountId).start(next: { settings in
        update { $0.settings = settings }
    }))
    let inputObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { _ in
        update {
            $0.sendWithReturn = FastSettings.sendingType == .enter
            $0.sendsLargePhotos = FastSettings.sendLargePhotos
        }
    }
    disposables.add(ActionDisposable { NotificationCenter.default.removeObserver(inputObserver) })
    disposables.add((context.engine.peers.updatedChatListFilters() |> deliverOnMainQueue).start(next: { folders in
        update { $0.folders = folders }
    }))

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let values: [RegramParityRow]
        if category == "input" {
            values = regramParitySupplement("input") + regramParityRows("input") + regramParitySupplement("pangu")
        } else if category == "messages", state.tab == "messageActions" {
            values = regramParitySupplement("messages") + regramParityRows(state.tab)
        } else if category == "media", state.tab == "media" {
            values = regramParitySupplement("media") + regramParityRows(state.tab)
        } else {
            values = regramParityRows(state.tab)
        }

        var currentHeader = ""
        var currentRows: [RegramLoomRow] = []
        var sectionCounter = 0

        func flushSection(footer: String = "") {
            guard !currentRows.isEmpty || !currentHeader.isEmpty || !footer.isEmpty else { return }
            let capturedRows = currentRows
            let header = currentHeader
            page.section(id: "sec_\(state.tab)_\(sectionCounter)", header: header, footer: footer) { rows in
                rows.append(contentsOf: capturedRows)
            }
            sectionCounter += 1
            currentHeader = ""
            currentRows = []
        }

        for value in values {
            switch value {
            case let .header(key):
                flushSection()
                currentHeader = regramParityText(key)
            case let .notice(key):
                flushSection(footer: regramParityText(key))
            case let .toggle(key, title, inverted):
                let current: Bool
                switch key {
                case "sendWithReturnKey": current = state.sendWithReturn
                case "sendLargePhotos": current = state.sendsLargePhotos
                default: current = state.settings[key].bool
                }
                currentRows.append(page.toggleRow(id: "parity." + key, title: regramParityText(title), on: inverted ? !current : current, action: {
                    toggleSetting(key)
                }))
            case let .picker(key, title):
                if key == "features.chatListStartupFolderMode" {
                    let current = state.settings[key].string
                    let folders = state.folders.compactMap { filter -> (id: Int32, title: String)? in
                        if case let .filter(id, title, _, _) = filter { return (id, title.text) }
                        return nil
                    }
                    let selectedId = RegramChatListPolicy.startupFolderId(settings: state.settings, accountId: accountId, folders: folders)
                    var options: [(value: String, title: String)] = ["telegram", "last"].map { mode in
                        ("mode:" + mode, regramParityText("features.ChatListStartupFolder." + mode))
                    }
                    var currentToken = "mode:" + current
                    for (folderIndex, filter) in state.folders.enumerated() {
                        let name: String
                        let token: String
                        switch filter {
                        case .allChats:
                            name = regramParityText("Native.AllChats")
                            token = "folder:allChats"
                        case let .filter(_, title, _, _):
                            name = title.text
                            token = "folder:\(folderIndex):\(name)"
                        }
                        let isSelected = current == "specific" && selectedId == (filter.id == 0 ? -1 : filter.id)
                        if isSelected { currentToken = token }
                        options.append((token, name))
                    }
                    currentRows.append(page.selectorRow(id: "parity." + key, title: regramParityText(title), current: currentToken, options: options, onSelect: { token in
                        if token.hasPrefix("mode:") {
                            setSetting(key, .string(String(token.dropFirst(5))))
                        } else if token == "folder:allChats" {
                            setSetting("features.startupFolders", RegramChatListPolicy.StartupFolder.allChats.storedValue)
                        } else if token.hasPrefix("folder:") {
                            let rest = token.dropFirst(7)
                            if let colon = rest.firstIndex(of: ":") {
                                let name = String(rest[rest.index(after: colon)...])
                                setSetting("features.startupFolders", RegramChatListPolicy.StartupFolder.named(name).storedValue)
                            }
                        }
                    }))
                } else {
                    let current = state.settings[key]
                    let options = (RegramSetting.byKey[key]?.choices ?? []).map { choice in
                        (value: choice, title: regramParityValueTitle(key, choice))
                    }
                    currentRows.append(page.selectorRow(id: "parity." + key, title: regramParityText(title), current: current, options: options, onSelect: { choice in
                        setSetting(key, choice)
                    }))
                }
            case let .slider(key):
                flushSection()
                let range = key == "stickerSize" ? RGMediaPolicy.stickerSizeRange : 0...100
                let lower = Double(range.lowerBound)
                let upper = Double(range.upperBound)
                let span = max(1.0, upper - lower)
                let raw = min(range.upperBound, max(range.lowerBound, state.settings[key].integer))
                let normalized = (Double(raw) - lower) / span
                currentRows.append(page.sliderRow(
                    id: "parity." + key,
                    title: regramParityText(key == "outgoingPhotoQuality" ? "Native.Quality" : "Settings.Stickers.Size"),
                    value: normalized,
                    markers: ["\(range.lowerBound)%", "\(range.upperBound)%"],
                    displayValue: "\(raw)%",
                    onChange: { sliderValue in
                        let clamped = max(0.0, min(1.0, sliderValue))
                        let next = Int64((lower + clamped * span).rounded())
                        setSetting(key, .integer(min(range.upperBound, max(range.lowerBound, next))))
                    }
                ))
            case let .action(id, title):
                let summary: String
                switch id {
                case "inlineBotRules": summary = regramString(state.settings["features.autoInlineBotEnabled"].bool ? "ChatPreferences.On" : "ChatPreferences.Off")
                case "linkPreviewSettings": summary = regramString(state.settings["fixLinkPreviews"].bool ? "ChatPreferences.On" : "ChatPreferences.Off")
                default: summary = ""
                }
                currentRows.append(page.linkRow(id: "parity." + id, title: regramParityText(title), value: summary, action: {
                    openSubpage(id)
                }))
            }
        }
        flushSection()

        let loomTabs: [RegramLoomTab] = tabs.count > 1 ? tabs.map {
            RegramLoomTab(id: $0, title: regramParityText("Settings.CategoryTab." + $0))
        } : []
        let selectedIndex = tabs.firstIndex(of: state.tab) ?? 0
        return (page, page.buildState(tabs: loomTabs, selectedTab: selectedIndex, focusItem: resolvedFocus))
    }

    return host.makeController(
        context: context,
        title: regramParityText("Settings.ProCategory." + category),
        identifier: "regram.pro." + category,
        state: signal,
        onTab: { tabId in update { $0.tab = tabId } },
        onDeinit: { disposables.dispose() }
    )
}

public func RegramMessagesSettingsController(context: any AccountContextProtocol, initialTab: String? = nil, focus: String? = nil) -> ViewController {
    regramMessageMediaController(context: context, category: "messages", initialTab: initialTab, focus: focus)
}

public func RegramInputSettingsController(context: any AccountContextProtocol, focus: String? = nil) -> ViewController {
    regramMessageMediaController(context: context, category: "input", initialTab: nil, focus: focus)
}

public func RegramMediaSettingsController(context: any AccountContextProtocol, initialTab: String? = nil, focus: String? = nil) -> ViewController {
    regramMessageMediaController(context: context, category: "media", initialTab: initialTab, focus: focus)
}
