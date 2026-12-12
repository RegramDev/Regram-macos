import Cocoa
import InAppSettings
import InputDataUI
import Localization
import RezaCore
import RezaSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public enum RegramNativeNavigation {
    public static func visibility(context: any AccountContextProtocol) -> Signal<(contacts: Bool, calls: Bool), NoError> {
        baseAppSettings(accountManager: context.sharedContext.accountManager) |> map { native in
            (native.showContactsTab, native.showCallsTab)
        }
    }

    public static func update(context: any AccountContextProtocol, contacts: Bool, calls: Bool) -> Signal<Void, NoError> {
        RegramPreferences.shared.update(accountId: context.peerId.toInt64()) { settings in
            var configuration = RegramBottomBarSettings(settings: settings)
            configuration.setVisible(.contacts, visible: contacts)
            configuration.apply(to: &settings)
        }
        return updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager) {
            $0.withUpdatedShowContactsTab(contacts).withUpdatedShowCallsTab(calls)
        }
    }
}

public func RegramNavigationController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    func update(_ transform: (inout RegramBottomBarSettings) -> Void) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var configuration = RegramBottomBarSettings(settings: settings)
            transform(&configuration)
            configuration.apply(to: &settings)
        }
    }
    let bottomBar = regramPreferenceChanges(accountId: accountId, keys: RegramBottomBarSettings.preferenceKeys)
        |> map { (RegramBottomBarSettings(settings: $0), $0["native.showNewsTab"].bool) }
        |> distinctUntilChanged(isEqual: ==)
    let nativeTabs = baseAppSettings(accountManager: context.sharedContext.accountManager)
        |> map { ($0.showContactsTab, $0.showCallsTab) }
        |> distinctUntilChanged(isEqual: ==)
    let focus = focusSetting == "visibility" ? "contacts" : focusSetting
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(bottomBar, nativeTabs, appearanceSignal) |> map { bottomBarState, nativeTabs, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let configuration = bottomBarState.0
        let showNews = bottomBarState.1
        let showContacts = nativeTabs.0
        let showCalls = nativeTabs.1
        let page = RegramLoomDeclarativePage()
        page.section(id: "visibility", header: regramString("RG.BottomBarLayout.Visibility")) { rows in
            rows.append(page.toggleRow(id: "bottomBar.contacts", title: regramString("RG.BottomBarLayout.Item.contacts"), on: showContacts, action: {
                let next = !showContacts
                update { $0.setVisible(.contacts, visible: next) }
                _ = updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.withUpdatedShowContactsTab(next) }.startStandalone()
            }))
            rows.append(page.toggleRow(id: "bottomBar.calls", title: L.generalSettings.showCallsTab, on: showCalls, action: {
                _ = updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.withUpdatedShowCallsTab(!$0.showCallsTab) }.startStandalone()
            }))
            rows.append(page.toggleRow(id: "bottomBar.news", title: regramString("Settings.ShowNewsTab"), on: showNews, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0["native.showNewsTab"] = .bool(!$0["native.showNewsTab"].bool) }
            }))
        }
        page.section(id: "options", header: regramString("RG.BottomBarLayout.Options")) { rows in
            rows.append(page.toggleRow(id: "bottomBar.labels", title: regramString("RG.BottomBarLayout.ShowLabels"), on: configuration.showLabels, action: {
                update { $0.showLabels.toggle() }
            }))
            rows.append(page.toggleRow(id: "bottomBar.automaticWidth", title: regramString("Settings.Tabs.Width.Automatic"), on: configuration.automaticWidth, action: {
                update { $0.automaticWidth.toggle() }
            }))
        }
        if !configuration.automaticWidth {
            let percent = Int(max(50, min(100, configuration.buttonWidthFillRatio)))
            let normalized = Double(percent - 50) / 50.0
            page.section(id: "width") { rows in
                rows.append(page.sliderRow(id: "bottomBar.width", title: regramString("RG.BottomBarLayout.Width"), value: normalized, markers: ["50%", "100%"], displayValue: "\(percent)%", onChange: { value in
                    let clamped = max(0.0, min(1.0, value))
                    let next = Int32(50 + Int((clamped * 50.0).rounded()))
                    update {
                        $0.automaticWidth = false
                        $0.buttonWidthFillRatio = max(50, min(100, next))
                    }
                }))
            }
        }
        return (page, page.buildState(focusItem: focus))
    }
    return host.makeController(context: context, title: regramString("RG.BottomBarLayout"), identifier: "regram.bottomBar", state: signal)
}
