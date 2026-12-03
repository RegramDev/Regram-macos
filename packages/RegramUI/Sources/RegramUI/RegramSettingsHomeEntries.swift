import Cocoa
import TGUIKit
import InputDataUI
import RegramCore
import TelegramTheme

private func regramHighlightedSearchTitle(_ title: String, query: String, language: String) -> NSAttributedString {
    let attributed = NSMutableAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .regular), .foregroundColor: theme.colors.text])
    let locale = Locale(identifier: language)
    let tokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    for token in tokens where !token.isEmpty {
        var searchRange = title.startIndex..<title.endIndex
        while let found = title.range(of: token, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: searchRange, locale: locale) {
            let nsRange = NSRange(found, in: title)
            attributed.addAttributes([.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: theme.colors.accent], range: nsRange)
            if found.upperBound >= title.endIndex { break }
            searchRange = found.upperBound..<title.endIndex
        }
    }
    return attributed
}

func regramSettingsHomeEntries(query: String, language: String, update: @escaping (String) -> Void, open: @escaping (String) -> Void) -> [InputDataEntry] {
    var builder = RegramPageBuilder(page: "pro.home")
    builder.section()
    builder.search("search", value: query, placeholder: regramString("Settings.Search.Placeholder"), update: update)
    let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedQuery.isEmpty {
        let groups: [[RegramCategory]] = [[.messages, .input, .translation, .media], [.privacy, .appearance, .notifications], [.network, .tools]]
        for group in groups {
            builder.section()
            for category in group where category != .notifications || RegramSettingsScope.includesNotifications {
                builder.row("category." + category.rawValue, title: regramString("Settings.ProCategory." + category.rawValue), type: .next, icon: RegramSettingsArtwork.category(category), description: regramString("Settings.ProCategory." + category.rawValue + ".Description"), action: { open("pro." + category.rawValue) })
            }
        }
        builder.section()
        builder.row("localGifts", title: regramString("Showroom.Title"), type: .next, icon: RegramSettingsArtwork.symbolImage("sparkles"), description: regramString("Showroom.Description"), action: { open("localGifts") })
    } else {
        let results = RegramSettingsCatalog.results(query: trimmedQuery, language: language)
        let grouped = Dictionary(grouping: results, by: { $0.page == "pro.home" ? "Settings.Pro.Title" : $0.pageTitleKey })
        var seen = Set<String>()
        for result in results {
            let group = result.page == "pro.home" ? "Settings.Pro.Title" : result.pageTitleKey
            guard seen.insert(group).inserted else { continue }
            builder.section(group)
            for result in grouped[group] ?? [] {
                let title = regramString(result.titleKey)
                let icon = result.page == "localGifts" || result.key == "localGifts" ? RegramSettingsArtwork.symbolImage("sparkles") : RegramSettingsArtwork.category(result.category)
                let description = result.page == "pro.home" && result.key == "localGifts" ? regramString("Showroom.Description") : nil
                builder.row("result." + result.sourceIdentifier, title: title, type: .next, attributed: regramHighlightedSearchTitle(title, query: trimmedQuery, language: language), icon: icon, description: description, action: {
                    open(result.destination)
                })
            }
        }
        if results.isEmpty {
            builder.section()
            builder.custom("empty", equatable: InputDataEquatable(query), item: { size, stableId in RegramEmptyRowItem(size, stableId: stableId, height: 180, text: regramString("Settings.Search.NoResults")) })
        }
    }
    return builder.entries
}
