import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import RegramCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

func RegramHomeLoomController(context: any AccountContextProtocol, open: @escaping (String) -> Void) -> ViewController {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return ViewController()
    }
    let images = RegramLoomImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let libraries = LoomLibraries([LoomTelegramLibraries.regramHome])
    libraries.implementSource("regramHome.state") { args, _, update in
        let query = args.first?.asString ?? ""
        let disposable = (appearanceSignal |> deliverOnMainQueue).startStrict(next: { _ in
            let language = appCurrentLanguage.primaryLanguage.languageCode
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            var groups: [Value] = []
            if trimmed.isEmpty {
                let categoryGroups: [[RegramCategory]] = [
                    [.messages, .input, .translation, .media],
                    [.privacy, .appearance, .notifications],
                    [.network, .tools]
                ]
                for (index, group) in categoryGroups.enumerated() {
                    let rows: [Value] = group.compactMap { category in
                        guard category != .notifications || RegramSettingsScope.includesNotifications else { return nil }
                        return .record([
                            "id": .string("category." + category.rawValue),
                            "title": .string(regramString("Settings.ProCategory." + category.rawValue)),
                            "desc": .string(regramString("Settings.ProCategory." + category.rawValue + ".Description")),
                            "icon": .string("regram:cat:" + category.rawValue),
                            "destination": .string("pro." + category.rawValue),
                            "spans": .null
                        ])
                    }
                    if !rows.isEmpty {
                        groups.append(.record([
                            "id": .string("group_\(index)"),
                            "header": .string(""),
                            "rows": .list(rows)
                        ]))
                    }
                }
                groups.append(.record([
                    "id": .string("group_showroom"),
                    "header": .string(""),
                    "rows": .list([
                        .record([
                            "id": .string("localGifts"),
                            "title": .string(regramString("Showroom.Title")),
                            "desc": .string(regramString("Showroom.Description")),
                            "icon": .string("regram:sym:sparkles"),
                            "destination": .string("localGifts"),
                            "spans": .null
                        ])
                    ])
                ]))
            } else {
                let results = RegramSettingsCatalog.results(query: trimmed, language: language)
                let grouped = Dictionary(grouping: results, by: { $0.page == "pro.home" ? "Settings.Pro.Title" : $0.pageTitleKey })
                var seen = Set<String>()
                for result in results {
                    let groupKey = result.page == "pro.home" ? "Settings.Pro.Title" : result.pageTitleKey
                    guard seen.insert(groupKey).inserted else { continue }
                    let rows: [Value] = (grouped[groupKey] ?? []).map { entry in
                        let title = regramString(entry.titleKey)
                        let icon = (entry.page == "localGifts" || entry.key == "localGifts")
                            ? "regram:sym:sparkles"
                            : "regram:cat:" + entry.category.rawValue
                        let desc = entry.page == "pro.home" && entry.key == "localGifts"
                            ? regramString("Showroom.Description")
                            : ""
                        return .record([
                            "id": .string("result." + entry.sourceIdentifier),
                            "title": .string(title),
                            "desc": .string(desc),
                            "icon": .string(icon),
                            "destination": .string(entry.destination),
                            "spans": regramLoomHighlightSpans(title, query: trimmed, language: language)
                        ])
                    }
                    groups.append(.record([
                        "id": .string("search_" + groupKey),
                        "header": .string(regramString(groupKey)),
                        "rows": .list(rows)
                    ]))
                }
            }
            update(.record([
                "placeholder": .string(regramString("Settings.Search.Placeholder")),
                "empty": .string(regramString("Settings.Search.NoResults")),
                "groups": .list(groups),
                "searching": .bool(!trimmed.isEmpty)
            ]))
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("regramHome.open") { args, _ in
        guard let destination = args.first?.asString, !destination.isEmpty else { return }
        open(destination)
    }
    guard let controller = LoomScreens.make(
        .bundled(id: "regram.home", bundle: .module),
        environment: environment,
        account: context,
        title: regramString("Settings.Pro.Title"),
        libraries: libraries,
        images: images
    ) else {
        return ViewController()
    }
    tagRegramLoomScreen(controller, identifier: "regram.pro.home")
    return controller
}
