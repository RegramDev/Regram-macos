import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public func RegramContextMenuController(context: any AccountContextProtocol) -> ViewController {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return ViewController()
    }
    let accountId = context.peerId.toInt64()
    func visible(_ settings: RegramAccountSettings) -> [RGContextMenuItemId] {
        let available = RegramMessageMenuInventory.shared.available()
        return RegramContextMenuConfiguration(settings: settings).order.filter { available.contains($0) }
    }
    let libraries = LoomLibraries([LoomTelegramLibraries.regramContextMenu])
    libraries.implementSource("regramContextMenu.state") { _, _, update in
        let inventorySignal: Signal<Void, NoError> = Signal { subscriber in
            let observer = NotificationCenter.default.addObserver(forName: RegramMessageMenuInventory.didChange, object: nil, queue: .main) { _ in
                subscriber.putNext(())
            }
            subscriber.putNext(())
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        }
        let disposable = (combineLatest(regramPreferenceChanges(accountId: accountId), inventorySignal, appearanceSignal) |> deliverOnMainQueue).startStrict(next: { settings, _, _ in
            let configuration = RegramContextMenuConfiguration(settings: settings)
            let items: [Value] = visible(settings).map { id in
                .record([
                    "id": .string(id.rawValue),
                    "title": .string(regramString("menu." + id.rawValue)),
                    "enabled": .bool(configuration.isEnabled(id))
                ])
            }
            update(.record([
                "items": .list(items),
                "notice": .string(regramString("ios.Settings.ContextMenu.Notice")),
                "moveUp": .string(regramString("messageMenu.moveUp")),
                "moveDown": .string(regramString("messageMenu.moveDown")),
                "reset": .string(regramString("messageMenu.reset")),
                "resetConfirm": .string(regramString("ios.Settings.ContextMenu.Notice"))
            ]))
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("regramContextMenu.toggle") { args, _ in
        guard let raw = args.first?.asString, let id = RGContextMenuItemId(rawValue: raw) else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            if let key = RegramContextMenuConfiguration.settingKey(id) {
                settings[key] = .bool(!settings[key].bool)
            } else {
                var disabled = Set(settings["contextMenuDisabledItems"].strings)
                if disabled.contains(id.rawValue) {
                    disabled.remove(id.rawValue)
                } else {
                    disabled.insert(id.rawValue)
                }
                settings["contextMenuDisabledItems"] = .strings(disabled.sorted())
            }
        }
    }
    libraries.implementAction("regramContextMenu.reorder") { args, _ in
        guard args.count >= 2, let from = args[0].asInt, let to = args[1].asInt else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var items = visible(settings)
            guard items.indices.contains(from), items.indices.contains(to), from != to else { return }
            let moved = items.remove(at: from)
            items.insert(moved, at: to)
            settings["contextMenuOrder"] = .strings(RegramContextMenuConfiguration(settings: settings).reorderingVisible(items).map(\.rawValue))
        }
    }
    libraries.implementAction("regramContextMenu.reset") { _, _ in
        RegramPreferences.shared.update(accountId: accountId) { settings in
            settings.values.removeValue(forKey: "contextMenuOrder")
            settings.values.removeValue(forKey: "contextMenuDisabledItems")
            for id in RGContextMenuItemId.allCases {
                if let key = RegramContextMenuConfiguration.settingKey(id) {
                    settings.values.removeValue(forKey: key)
                }
            }
        }
    }
    guard let controller = LoomScreens.make(
        .bundled(id: "regram.contextmenu", bundle: .module),
        environment: environment,
        account: context,
        title: regramString("ios.Settings.ContextMenu"),
        libraries: libraries
    ) else {
        return ViewController()
    }
    tagRegramLoomScreen(controller, identifier: "regram.contextMenu")
    return controller
}
