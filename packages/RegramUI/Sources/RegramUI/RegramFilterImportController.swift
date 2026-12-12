import AlertsUI
import Cocoa
import InputDataUI
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public func RegramFilterImportController(context: any AccountContextProtocol, data: Data) -> ViewController? {
    guard let imported = try? RegramFilterImport(data: data) else { return nil }
    let accountId = context.peerId.toInt64()
    var applied = false
    func applyImport() {
        guard !applied, !context.isFrozen else { return }
        applied = true
        var addedCount = 0
        RegramPreferences.shared.update(accountId: accountId) { settings in
            let result = imported.merging(into: settings.filterRules)
            settings.filterRules = result.rules
            addedCount = result.addedCount
        }
        context.bindings.rootNavigation().back()
        let text = addedCount == 0 ? regramString("MessageFilter.AlreadyExists") : regramString("MessageFilter.Imported").replacingOccurrences(of: "%@", with: String(addedCount))
        showModalText(for: context.window, text: text)
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let plan = imported.plan(existing: settings.filterRules)
        let page = RegramLoomDeclarativePage()
        let summaryFooter = plan.conflictingIdentifierCount > 0 ? regramString("MessageFilter.ImportPreview.ConflictNotice") : ""
        page.section(id: "summary", header: regramString("MessageFilter.ImportPreview.Notice"), footer: summaryFooter) { rows in
            rows.append(page.valueRow(id: "messageFilter.import.added", title: regramString("MessageFilter.ImportPreview.Added"), value: String(plan.addedCount)))
            rows.append(page.valueRow(id: "messageFilter.import.duplicates", title: regramString("MessageFilter.ImportPreview.Duplicates"), value: String(plan.duplicateCount)))
            if plan.conflictingIdentifierCount > 0 {
                rows.append(page.valueRow(id: "messageFilter.import.conflicts", title: regramString("MessageFilter.ImportPreview.Conflicts"), value: String(plan.conflictingIdentifierCount)))
            }
        }
        page.section(id: "confirm", footer: plan.addedCount == 0 ? regramString("MessageFilter.AlreadyExists") : "") { rows in
            rows.append(page.actionRow(id: "messageFilter.import.confirm", title: regramString("MessageFilter.Import"), enabled: plan.addedCount > 0, action: applyImport))
        }
        for (position, entry) in plan.entries.enumerated() {
            let status: String
            switch entry.disposition {
            case .added: status = "MessageFilter.ImportPreview.NewRule"
            case .duplicate: status = "MessageFilter.AlreadyExists"
            case .conflictingIdentifier: status = "MessageFilter.ImportPreview.NewIdentifier"
            }
            var details = [String(position + 1) + " · " + regramString(status)]
            details.append(regramString(entry.rule.isEnabled ? "MessageFilter.ImportPreview.Enabled" : "MessageFilter.Rule.Disabled"))
            details.append(regramString(entry.rule.isException ? "MessageFilter.Rule.Keep" : "MessageFilter.Rule.Hide"))
            if entry.rule.isRegex { details.append(regramString("MessageFilter.Rule.Regex")) }
            if !entry.rule.isValid { details.append(regramString("MessageFilter.Rule.InvalidRegex")) }
            let scope = entry.rule.peerIds.isEmpty ? regramString("MessageFilter.Rule.AllChats") : regramString("MessageFilter.Rule.SelectedChats") + ": " + Set(entry.rule.peerIds).sorted().map(String.init).joined(separator: ", ")
            details.append(scope)
            page.section(id: "entry_\(position)", header: details.joined(separator: " · ")) { rows in
                rows.append(page.textBlockRow(id: "entry_pattern_\(position)", title: entry.rule.pattern))
            }
        }
        return (page, page.buildState())
    }
    return host.makeController(
        context: context,
        title: regramString("MessageFilter.ImportPreview.Title"),
        identifier: "regram.messageFilter.import",
        state: signal
    )
}
