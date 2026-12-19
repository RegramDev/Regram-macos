import Cocoa
import InputDataUI
import RezaCore
import RezaSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

func regramAppendStoriesSettings(to page: RegramLoomDeclarativePage, context: any AccountContextProtocol, settings: RegramAccountSettings) {
    let accountId = context.peerId.toInt64()
    page.section(id: "stories_main", header: regramString("AutoDownloadSettings.Stories")) { rows in
        let items = [("hideStories", "Settings.Stories.Hide"), ("warnOnStoriesOpen", "Settings.Stories.WarnBeforeView"), ("showRepostToStoryV2", "Share.RepostToStory")]
        for (key, title) in items {
            let rowId = "stories." + (key == "showRepostToStoryV2" ? "showRepostToStory" : key)
            rows.append(page.toggleRow(id: rowId, title: regramString(title).replacingOccurrences(of: "\n", with: " "), on: settings[key].bool, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0[key] = .bool(!$0[key].bool) }
            }))
        }
    }
    if settings["canUseStealthMode"].bool {
        page.section(id: "stories_stealth", footer: regramString("Story.StealthMode.ControlText")) { rows in
            rows.append(page.toggleRow(id: "stories.storyStealthMode", title: regramString("Story.StealthMode.Title"), on: settings["storyStealthMode"].bool, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0["storyStealthMode"] = .bool(!$0["storyStealthMode"].bool) }
            }))
        }
    }
    page.section(id: "stories_extra") { rows in
        for (key, title) in [("features.hideTopStories", "features.HideTopStories"), ("features.disableChatAvatarStories", "features.DisableChatAvatarStories")] {
            let short = String(key.dropFirst("features.".count))
            rows.append(page.toggleRow(id: "stories." + short, title: regramString(title), on: settings[key].bool, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0[key] = .bool(!$0[key].bool) }
            }))
        }
    }
}

public func RegramStoriesSettingsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        regramAppendStoriesSettings(to: page, context: context, settings: settings)
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(context: context, title: regramString("AutoDownloadSettings.Stories"), identifier: "regram.stories", state: signal)
}

func regramAppendProfilesSettings(to page: RegramLoomDeclarativePage, context: any AccountContextProtocol, settings: RegramAccountSettings) {
    let accountId = context.peerId.toInt64()
    page.section(id: "profiles_main", header: regramString("Settings.Profiles.Header")) { rows in
        let values: [(String, String, String?)] = [
            ("showProfileId", "Settings.ShowProfileID", nil),
            ("showDC", "Settings.ShowDC", nil),
            ("showRegDate", "Settings.ShowRegDate", "Settings.ShowRegDate.Notice"),
            ("showCreationDate", "Settings.ShowCreationDate", "Settings.ShowCreationDate.Notice"),
            ("showMutualContact", "Settings.ShowMutualContact", nil),
            ("profileDefaultTabGroupsInCommon", "Settings.Profiles.DefaultTabGroupsInCommon", "Settings.Profiles.DefaultTabGroupsInCommon.Notice"),
            ("confirmCalls", "Settings.CallConfirmation", "Settings.CallConfirmation.Notice")
        ]
        for (key, title, notice) in values {
            rows.append(page.toggleRow(id: "profiles." + key, title: regramString(title), desc: notice.map(regramString) ?? "", on: settings[key].bool, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0[key] = .bool(!$0[key].bool) }
            }))
        }
        let visibleGroupItems = RegramGroupProfileSettingItem.allCases.filter { $0.isVisible(settings: settings) }.count
        rows.append(page.linkRow(id: "profiles.groupProfileSettings", title: regramString("features.GroupProfileSettings"), value: "\(visibleGroupItems)/\(RegramGroupProfileSettingItem.allCases.count)", action: {
            context.bindings.rootNavigation().push(RegramGroupProfileSettingsController(context: context))
        }))
    }
}

public func RegramProfilesSettingsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        regramAppendProfilesSettings(to: page, context: context, settings: settings)
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(context: context, title: regramString("Settings.Profiles.Header"), identifier: "regram.profiles", state: signal)
}

public func RegramGroupProfileSettingsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "group_profile", footer: regramString("features.GroupProfileSettings.Footer")) { rows in
            for item in RegramGroupProfileSettingItem.allCases {
                rows.append(page.toggleRow(id: "groupProfile." + item.rawValue, title: regramString("features.GroupProfileSettings.Item." + item.rawValue), on: item.isVisible(settings: settings), action: {
                    RegramPreferences.shared.update(accountId: accountId) { next in
                        let visible = !item.isVisible(settings: next)
                        item.setVisible(visible, settings: &next)
                    }
                }))
            }
        }
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(context: context, title: regramString("features.GroupProfileSettings"), identifier: "regram.groupProfile", state: signal)
}

func regramAppendAppearanceSettings(to page: RegramLoomDeclarativePage, context: any AccountContextProtocol, settings: RegramAccountSettings) {
    let accountId = context.peerId.toInt64()
    if settings["canUseNY"].bool {
        let styleOptions = ["default", "snow", "lightning"].map { (value: $0, title: regramString("Settings.NY.Style." + $0)) }
        page.section(id: "appearance_ny", header: regramString("Settings.NY.Header"), footer: regramString("Settings.NY.Notice")) { rows in
            rows.append(page.selectorRow(id: "appearance.nyStyle", title: regramString("Settings.NY.Style"), current: settings["nyStyle"].string, options: styleOptions, onSelect: { style in
                RegramPreferences.shared.update(accountId: accountId) { $0["nyStyle"] = .string(style) }
            }))
        }
    }
    page.section(id: "appearance_interface", header: regramString("Settings.Section.Interface"), footer: regramString("features.HideTabBarPermissionWarnings.Notice")) { rows in
        rows.append(page.linkRow(id: "appearance.folderTags", title: regramString("Settings.FolderTags"), action: {
            RegramUIHooks.shared.openNativeSettings(context, "folderTags")
        }))
        rows.append(page.linkRow(id: "appearance.bottomBarLayout", title: regramString("Settings.Tabs.Customize"), action: {
            context.bindings.rootNavigation().push(RegramNavigationController(context: context))
        }))
        rows.append(page.linkRow(id: "appearance.appIcon", title: regramString("Appearance.ChangeIcon"), action: {
            RegramUIHooks.shared.openNativeSettings(context, "appIcon")
        }))
        rows.append(page.toggleRow(id: "appearance.hideTabBarPermissionWarnings", title: regramString("features.HideTabBarPermissionWarnings"), on: settings["features.hideTabBarPermissionWarnings"].bool, action: {
            RegramPreferences.shared.update(accountId: accountId) { $0["features.hideTabBarPermissionWarnings"] = .bool(!$0["features.hideTabBarPermissionWarnings"].bool) }
        }))
    }
}

public func RegramAppearanceSettingsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        regramAppendAppearanceSettings(to: page, context: context, settings: settings)
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(context: context, title: regramString("Settings.Section.Interface"), identifier: "regram.appearance", state: signal)
}

public func RegramAppearanceCategoryController(context: any AccountContextProtocol, focusSetting: String? = nil, page pageName: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        regramAppendAppearanceSettings(to: page, context: context, settings: settings)
        regramAppendProfilesSettings(to: page, context: context, settings: settings)
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(context: context, title: regramString("category.appearance"), identifier: "regram.appearance.category", state: signal)
}
