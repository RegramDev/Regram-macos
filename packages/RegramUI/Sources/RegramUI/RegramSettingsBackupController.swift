import AlertsUI
import Cocoa
import InAppSettings
import InputDataUI
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private struct RegramBackupState: Equatable {
    var categories = Set(RegramBackupCategory.available)
    var candidate: RegramSettingsBackup?
    var importing = false
}

public func RegramSettingsBackupController(context: any AccountContextProtocol, focusSetting: String? = nil, initialBackup: RegramSettingsBackup? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let initial = RegramBackupState(candidate: initialBackup)
    let stateValue = Atomic(value: initial)
    let promise = ValuePromise(initial)
    let actions = DisposableSet()
    func update(_ transform: (inout RegramBackupState) -> Void) {
        promise.set(stateValue.modify { value in var copy = value; transform(&copy); return copy })
    }
    func presentError() {
        showModalText(for: context.window, text: regramString("Backup.Error.Notice"), title: regramString("Backup.Error"))
    }
    func export(_ categories: Set<RegramBackupCategory>) {
        actions.add((RegramNativeNavigation.visibility(context: context) |> take(1) |> deliverOnMainQueue).start(next: { native in
            var snapshot = RegramPreferences.shared.settings(accountId: accountId)
            snapshot["native.showContactsTab"] = .bool(native.contacts)
            snapshot["native.showCallsTab"] = .bool(native.calls)
            snapshot["sendWithReturnKey"] = .bool(FastSettings.sendingType == .enter)
            snapshot["sendLargePhotos"] = .bool(FastSettings.sendLargePhotos)
            var layout = RegramBottomBarSettings(settings: snapshot)
            layout.setVisible(.contacts, visible: native.contacts)
            layout.apply(to: &snapshot)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = RegramSettingsBackup.filename
            panel.allowedFileTypes = ["json"]
            panel.beginSheetModal(for: context.window) { result in
                guard result == .OK, let url = panel.url else { return }
                do { try RegramSettingsBackup(settings: snapshot, categories: categories).encoded().write(to: url, options: .atomic) }
                catch { presentError() }
            }
        }))
    }
    func importFile() {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["json", "data"]
        panel.allowsMultipleSelection = false
        update { $0.importing = true }
        panel.beginSheetModal(for: context.window) { result in
            guard result == .OK, let url = panel.url else { update { $0.importing = false }; return }
            DispatchQueue.global(qos: .userInitiated).async {
                let loaded = Result { try RegramSettingsBackup.read(from: url) }
                DispatchQueue.main.async {
                    update { $0.importing = false }
                    switch loaded {
                    case let .success(backup): update { $0.candidate = backup }
                    case .failure: presentError()
                    }
                }
            }
        }
    }
    func restore(_ backup: RegramSettingsBackup?, categories: Set<RegramBackupCategory>) {
        verifyAlert(for: context.window, header: regramString(backup == nil ? "Backup.Reset" : "Backup.Restore"), information: regramString(backup == nil ? "Backup.Reset.Notice" : "Backup.Restore.Notice"), successHandler: { _ in
            let source = backup ?? RegramSettingsBackup(values: [:])
            let selected = source.selectedValues(categories: categories)
            RegramPreferences.shared.update(accountId: accountId) { settings in
                settings = source.applying(to: settings, categories: categories, resetCategories: backup == nil ? categories : [], legacyAccountId: accountId)
                if categories.contains(.messages) { settings.values.removeValue(forKey: "sendWithReturnKey") }
                if categories.contains(.media) { settings.values.removeValue(forKey: "sendLargePhotos") }
            }
            if case let .bool(sendWithReturn)? = selected["sendWithReturnKey"] {
                FastSettings.changeSendingType(sendWithReturn ? .enter : .cmdEnter)
            } else if backup == nil && categories.contains(.messages) {
                FastSettings.changeSendingType(.enter)
            }
            if case let .bool(sendsLargePhotos)? = selected["sendLargePhotos"] {
                FastSettings.sendLargePhotos(sendsLargePhotos)
            } else if backup == nil && categories.contains(.media) {
                FastSettings.sendLargePhotos(false)
            }
            func completed() {
                showModalText(for: context.window, text: regramString("Backup.Done"), button: regramString("Common.RestartNow"), callback: { _ in RegramUIHooks.shared.restartApplication() })
            }
            if backup == nil && categories.contains(.appearance) || ["bottomBarLayout", "native.showContactsTab", "native.showCallsTab", "hideTabBar", "showTabNames", "tabBarWidthPercent"].contains(where: { selected[$0] != nil }) {
                let settings = RegramPreferences.shared.settings(accountId: accountId)
                let layout = RegramBottomBarSettings(settings: settings)
                actions.add((RegramNativeNavigation.update(context: context, contacts: layout.isVisible(.contacts), calls: settings["native.showCallsTab"].bool) |> deliverOnMainQueue).start(completed: completed))
            } else {
                completed()
            }
        })
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "actions", footer: regramString("Backup.Notice")) { rows in
            rows.append(page.actionRow(id: "backup.export", title: regramString("Backup.Export"), enabled: !state.categories.isEmpty, action: {
                let categories = stateValue.with { $0.categories }
                guard !categories.isEmpty else { return }
                export(categories)
            }))
            rows.append(page.actionRow(id: "backup.import", title: regramString("Backup.Import"), loading: state.importing, enabled: !state.importing, action: importFile))
        }
        page.section(id: "categories", header: regramString("Backup.Categories")) { rows in
            for category in RegramBackupCategory.available {
                let count = state.candidate.map { backup in " (\(backup.values.keys.filter { RegramSettingsBackup.category(for: $0) == category }.count))" } ?? ""
                rows.append(page.checkRow(id: "backup.category." + category.rawValue, title: regramString(category.titleKey) + count, on: state.categories.contains(category), action: {
                    update {
                        if $0.categories.contains(category) { $0.categories.remove(category) }
                        else { $0.categories.insert(category) }
                    }
                }))
            }
        }
        if let backup = state.candidate {
            let date = DateFormatter.localizedString(from: backup.createdAt, dateStyle: .medium, timeStyle: .none)
            page.section(id: "preview", header: regramString("Backup.Preview"), footer: regramString("Backup.Fonts.Notice")) { rows in
                rows.append(page.valueRow(id: "backup.previewSummary", title: "\(backup.selectedValues(categories: state.categories).count) " + regramString("Backup.Items"), value: date))
                rows.append(page.actionRow(id: "backup.restore", title: regramString("Backup.Restore"), enabled: !state.categories.isEmpty, action: {
                    let current = stateValue.with { $0 }
                    guard let backup = current.candidate, !current.categories.isEmpty else { return }
                    restore(backup, categories: current.categories)
                }))
                rows.append(page.actionRow(id: "backup.cancelPreview", title: regramString("Backup.CancelPreview"), action: {
                    update { $0.candidate = nil }
                }))
            }
        }
        page.section(id: "reset", footer: regramString("Backup.Reset.Notice")) { rows in
            rows.append(page.actionRow(id: "backup.reset", title: regramString("Backup.Reset"), color: "red", enabled: !state.categories.isEmpty, action: {
                let categories = stateValue.with { $0.categories }
                guard !categories.isEmpty else { return }
                restore(nil, categories: categories)
            }))
        }
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(
        context: context,
        title: regramString("Backup.Title"),
        identifier: "regram.backup",
        state: signal,
        onDeinit: { actions.dispose() }
    )
}
