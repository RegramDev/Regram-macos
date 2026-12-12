import ChatHistoryModel
import Foundation
import InputDataUI
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public func RegramInlineRulesController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    RegramLinkMetadata.shared.refreshIfNeeded(engine: context.engine)
    let rulesSignal = Signal<[RegramMetadataInlineRule], NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: RGLinkPreviewRules.didChangeNotification, object: nil, queue: .main) { _ in
            subscriber.putNext(RegramLinkMetadata.shared.currentInlineBotRules())
        }
        subscriber.putNext(RegramLinkMetadata.shared.currentInlineBotRules())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    }
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), rulesSignal, appearanceSignal) |> map { settings, rules, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "enabled", header: regramString("ios.features.InlineBots.Title"), footer: regramString("ios.features.AutoInlineBot.Footer")) { rows in
            rows.append(page.toggleRow(id: "inlineBots.enabled", title: regramString("ios.features.AutoInlineBot.Enabled"), on: settings["features.autoInlineBotEnabled"].bool, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0["features.autoInlineBotEnabled"] = .bool(!$0["features.autoInlineBotEnabled"].bool) }
            }))
        }
        if rules.isEmpty {
            page.section(id: "rules_empty", header: regramString("ios.features.InlineBotRules"), footer: regramString("ios.features.InlineBotRules.Footer")) { _ in }
        } else {
            for (index, rule) in rules.enumerated() {
                let isLast = index + 1 == rules.count
                page.section(id: "rule_\(index)", header: "@" + rule.username, footer: isLast ? regramString("ios.features.InlineBotRules.Footer") : "") { rows in
                    rows.append(page.textBlockRow(id: "inlineBots.rule.\(index)", title: rule.rules.joined(separator: "\n\n")))
                }
            }
        }
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(
        context: context,
        title: regramString("ios.features.InlineBots.Title"),
        identifier: "regram.inlineBots",
        state: signal
    )
}
