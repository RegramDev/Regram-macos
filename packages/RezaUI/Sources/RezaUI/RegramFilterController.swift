import AlertsUI
import Cocoa
import InputDataUI
import Localization
import Postbox
import RezaCore
import RezaSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

private struct FilterDraft: Equatable {
    var name = ""
    var pattern = ""
    var regex = false
    var editing = false
    var inputSync = 0
}

public func RegramFilterController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let draft = Atomic(value: FilterDraft())
    let promise = ValuePromise(FilterDraft(), ignoreRepeated: true)
    let selection = MetaDisposable()
    func currentRules() -> [RGMessageFilterRule] { RegramPreferences.shared.settings(accountId: accountId).filterRules }
    func update(_ transform: (inout FilterDraft) -> Void) {
        promise.set(draft.modify { current in var copy = current; transform(&copy); return copy })
    }
    func edit(_ id: String, transform: (inout RGMessageFilterRule) -> Void) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var rules = settings.filterRules
            guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
            transform(&rules[index])
            settings.filterRules = rules
        }
    }
    func remove(_ id: String) {
        RegramPreferences.shared.update(accountId: accountId) { $0.filterRules.removeAll { $0.id == id } }
    }
    func clearAll() {
        let count = currentRules().count
        guard count > 0 else { return }
        let message = regramString("MessageFilter.ClearAllConfirm").replacingOccurrences(of: "%@", with: String(count))
        verifyAlert(for: context.window, header: regramString("MessageFilter.ClearAll"), information: message, ok: regramString("MessageFilter.ClearAllAction"), successHandler: { _ in
            RegramPreferences.shared.update(accountId: accountId) { $0.filterRules = [] }
            showModalText(for: context.window, text: regramString("MessageFilter.ClearedAll"))
        })
    }
    func add() {
        let value = draft.with { $0 }
        let rule = RGMessageFilterRule(
            pattern: value.pattern.trimmingCharacters(in: .whitespacesAndNewlines),
            isRegex: value.regex,
            name: value.name
        )
        guard rule.isValid else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            guard !settings.filterRules.contains(where: { $0.hasSameDefinition(as: rule) }) else { return }
            settings.filterRules.append(rule)
        }
        update {
            $0.name = ""
            $0.pattern = ""
            $0.inputSync += 1
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { value, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let rule = RGMessageFilterRule(
            pattern: value.pattern.trimmingCharacters(in: .whitespacesAndNewlines),
            isRegex: value.regex,
            name: value.name
        )
        let reSieveStatus = regramString(settings["reSieveEnabled"].bool ? "ReSieve.Enabled" : "ReSieve.Disabled")
        page.section(id: "reSieve") { rows in
            rows.append(page.linkRow(id: "messageFilter.reSieve", title: regramString("ReSieve.Title"), value: reSieveStatus, action: {
                if #available(macOS 12, *) {
                    context.bindings.rootNavigation().push(RegramAdSamplesController(context: context))
                }
            }))
        }
        let subtitle = regramString("MessageFilter.SubTitle") + (value.regex ? "\n" + regramString("MessageFilter.Regex.Notice") : "")
        let canAdd = rule.isValid && !settings.filterRules.contains(where: { $0.hasSameDefinition(as: rule) })
        page.section(id: "addRule", footer: subtitle) { rows in
            rows.append(page.inputRow(
                id: "messageFilter.name",
                text: value.name,
                placeholder: regramString("MessageFilter.Rule.NamePlaceholder"),
                limit: 120,
                onChange: { text in update { $0.name = text } },
                onSubmit: add
            ))
            rows.append(page.inputRow(
                id: "messageFilter.input",
                text: value.pattern,
                placeholder: regramString(value.regex ? "MessageFilter.InputPlaceholderRegex" : "MessageFilter.InputPlaceholder"),
                limit: 8192,
                onChange: { text in update { $0.pattern = text } },
                onSubmit: add
            ))
            rows.append(page.toggleRow(id: "messageFilter.regex", title: regramString("MessageFilter.Regex"), on: value.regex, action: {
                update { $0.regex.toggle() }
            }))
            rows.append(page.actionRow(id: "messageFilter.add", title: regramString("MessageFilter.Add"), enabled: canAdd, action: add))
        }

        let rules = Array(settings.filterRules.reversed())
        var headerMenu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [
            ("export", regramString("MessageFilter.Export"), false, { if !currentRules().isEmpty { regramExportRules(context: context) } }),
            ("import", regramString("MessageFilter.Import"), false, { regramImportRules(context: context) }),
            ("test", regramString("MessageFilter.Test.Title"), false, { context.bindings.rootNavigation().push(RegramMessageFilterTestController(context: context, rules: currentRules())) })
        ]
        if !rules.isEmpty {
            headerMenu.append(("clearAll", regramString("MessageFilter.ClearAll"), true, clearAll))
        }
        page.section(id: "rules", header: regramString("MessageFilter.Keywords.Title"), footer: rules.isEmpty ? "" : regramString("MessageFilter.Rules.Notice"), headerMenu: headerMenu) { rows in
            if rules.isEmpty {
                rows.append(page.emptyRow(id: "filter_rules_empty", title: regramString("filter.empty")))
            } else {
                for rule in rules {
                    let preview = rule.pattern.prefix(120).prefix(while: { !$0.isNewline })
                    let patternPreview = preview.endIndex == rule.pattern.endIndex ? rule.pattern : "\(preview)…"
                    var details: [String] = []
                    if rule.displayName != nil { details.append(patternPreview) }
                    if !rule.isEnabled { details.append(regramString("MessageFilter.Rule.Disabled")) }
                    if rule.isException { details.append(regramString("MessageFilter.Rule.Keep")) }
                    if rule.isRegex { details.append(regramString("MessageFilter.Rule.Regex")) }
                    details.append(regramString(rule.peerIds.isEmpty ? "MessageFilter.Rule.AllChats" : "MessageFilter.Rule.SelectedChats") + (rule.peerIds.isEmpty ? "" : " (\(rule.peerIds.count))"))
                    if rule.isRegex && !rule.isValid { details.append(regramString("MessageFilter.Rule.InvalidRegex")) }
                    let menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [
                        ("toggle", regramString(rule.isEnabled ? "MessageFilter.Rule.Disable" : "MessageFilter.Rule.Enable"), false, { edit(rule.id) { $0.isEnabled.toggle() } }),
                        ("exception", regramString(rule.isException ? "MessageFilter.Rule.Hide" : "MessageFilter.Rule.Keep"), false, { edit(rule.id) { $0.isException.toggle() } }),
                        ("chats", regramString("MessageFilter.Rule.LimitToChats"), false, {
                            guard let current = currentRules().first(where: { $0.id == rule.id }) else { return }
                            selection.set((RegramUIHooks.shared.selectChats(context, current.peerIds.map(PeerId.init)) |> deliverOnMainQueue).start(next: { ids in
                                edit(rule.id) { $0.peerIds = ids.map { $0.toInt64() } }
                            }))
                        }),
                        ("regex", regramString(rule.isRegex ? "MessageFilter.Rule.MakePlain" : "MessageFilter.Rule.MakeRegex"), false, { edit(rule.id) { $0.isRegex.toggle() } }),
                        ("delete", regramString("MessageFilter.Rule.Delete"), true, { remove(rule.id) })
                    ]
                    let title = rule.displayName ?? patternPreview
                    let color = rule.isEnabled ? "text" : "secondary"
                    if value.editing {
                        rows.append(page.valueRow(id: "filter_rule_" + rule.id, title: title, desc: details.joined(separator: " · "), value: regramString("MessageFilter.Rule.Delete"), color: color, valueColor: "red", menu: menu, action: { remove(rule.id) }))
                    } else {
                        rows.append(page.linkRow(id: "filter_rule_" + rule.id, title: title, desc: details.joined(separator: " · "), color: color, menu: menu, action: {
                            if let current = currentRules().first(where: { $0.id == rule.id }) {
                                context.bindings.rootNavigation().push(RegramRuleController(context: context, rule: current))
                            }
                        }))
                    }
                }
            }
        }
        let doneBar = RegramLoomDoneBar(title: value.editing ? L.navigation.done : L.navigation.edit, enabled: true, loading: false, hidden: false)
        return (page, page.buildState(doneBar: doneBar, focusItem: focusSetting, inputSync: value.inputSync))
    }

    return host.makeController(
        context: context,
        title: regramString("MessageFilter.Title"),
        identifier: "regram.messageFilter",
        state: signal,
        onDone: { update { $0.editing.toggle() } },
        onDeinit: { selection.dispose() }
    )
}

private struct RuleEditState: Equatable {
    var name: String
    var pattern: String
    var shakeRevision = 0
}

public func RegramRuleController(context: any AccountContextProtocol, rule: RGMessageFilterRule) -> ViewController {
    let initial = RuleEditState(name: rule.displayName ?? "", pattern: rule.pattern)
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    func update(_ transform: (inout RuleEditState) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; transform(&copy); return copy })
    }
    func save() {
        let state = stateBox.with { $0 }
        var result = rule
        result.name = RGMessageFilterRule.normalizedName(state.name)
        result.pattern = state.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.isValid else {
            update { $0.shakeRevision += 1 }
            return
        }
        var duplicate = false
        RegramPreferences.shared.update(accountId: context.peerId.toInt64()) { settings in
            var rules = settings.filterRules
            if rules.contains(where: { $0.id != rule.id && $0.hasSameDefinition(as: result) }) {
                duplicate = true
                return
            }
            guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
            rules[index].name = result.name
            rules[index].pattern = result.pattern
            settings.filterRules = rules
        }
        if duplicate {
            update { $0.shakeRevision += 1 }
            return
        }
        context.bindings.rootNavigation().back()
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "ruleName", header: regramString("MessageFilter.Rule.NameHeader")) { rows in
            rows.append(page.inputRow(
                id: "filter_name",
                text: state.name,
                placeholder: regramString("MessageFilter.Rule.NamePlaceholder"),
                limit: 120,
                onChange: { value in update { $0.name = value } },
                onSubmit: save
            ))
        }
        page.section(id: "rule", header: regramString("MessageFilter.Rule.PatternHeader"), footer: regramString(rule.isRegex ? "MessageFilter.Rule.EditMessageRegex" : "MessageFilter.Rule.EditMessage")) { rows in
            rows.append(page.inputRow(
                id: "filter_pattern",
                text: state.pattern,
                label: regramString(rule.isRegex ? "MessageFilter.Rule.Regex" : "filter.keyword"),
                placeholder: regramString(rule.isRegex ? "MessageFilter.InputPlaceholderRegex" : "MessageFilter.InputPlaceholder"),
                limit: 8192,
                onChange: { value in update { $0.pattern = value } },
                onSubmit: save
            ))
        }
        let doneBar = RegramLoomDoneBar(title: "Navigation.Done", enabled: true, loading: false, hidden: false)
        return (page, page.buildState(doneBar: doneBar, shakeId: "filter_pattern", shakeRevision: state.shakeRevision))
    }
    return host.makeController(
        context: context,
        title: regramString("MessageFilter.Rule.EditTitle"),
        identifier: "regram.messageFilter.rule",
        state: signal,
        onDone: save
    )
}

private struct FilterTestState: Equatable {
    var text = ""
    var results: [RGMessageFilter.MatchResult] = []
    var running = false
    var generation = UUID()
}

public func RegramMessageFilterTestController(context: any AccountContextProtocol, rules: [RGMessageFilterRule]) -> ViewController {
    let stateBox = Atomic(value: FilterTestState())
    let promise = ValuePromise(FilterTestState(), ignoreRepeated: true)
    func update(_ transform: (inout FilterTestState) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; transform(&copy); return copy })
    }
    func cancel() {
        update {
            $0.generation = UUID()
            $0.running = false
        }
    }
    func runTest() {
        let current = stateBox.with { $0 }
        if current.running { cancel(); return }
        guard !context.isFrozen, !current.text.isEmpty else { return }
        let text = current.text
        let generation = UUID()
        update {
            $0.running = true
            $0.generation = generation
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var results: [RGMessageFilter.MatchResult] = []
            for rule in rules {
                guard stateBox.with({ $0.generation == generation }) else { return }
                results.append(RGMessageFilter.matchResult(rule: rule, text: text))
            }
            DispatchQueue.main.async {
                guard stateBox.with({ $0.generation == generation }) else { return }
                update {
                    if $0.text == text { $0.results = results }
                    $0.running = false
                }
            }
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { value, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "input", footer: regramString("MessageFilter.Test.Notice")) { rows in
            rows.append(page.inputRow(id: "filter_testText", text: value.text, limit: 64000, onChange: { text in
                update {
                    if $0.text != text {
                        $0.text = text
                        $0.results = []
                        $0.generation = UUID()
                        $0.running = false
                    }
                }
            }, onSubmit: runTest))
            rows.append(page.actionRow(id: "filter_runTest", title: regramString(value.running ? "Common.Cancel" : "MessageFilter.Test.Run"), loading: value.running, enabled: value.running || !value.text.isEmpty, action: runTest))
        }
        let matched = rules.enumerated().filter { value.results.indices.contains($0.offset) }
        if !matched.isEmpty {
            page.section(id: "results") { rows in
                for (index, rule) in matched {
                    let result = value.results[index]
                    let key: String
                    switch result {
                    case .matched: key = "MessageFilter.Test.Matched"
                    case .notMatched: key = "MessageFilter.Test.NotMatched"
                    case .disabled: key = "MessageFilter.Rule.Disabled"
                    case .invalidRegex: key = "MessageFilter.Rule.InvalidRegex"
                    case .timedOut: key = "MessageFilter.Test.TimedOut"
                    }
                    let title = rule.displayName ?? rule.pattern
                    let desc = rule.displayName != nil ? "\(rule.pattern) · \(regramString(rule.isException ? "MessageFilter.Rule.Keep" : "MessageFilter.Rule.Hide"))" : regramString(rule.isException ? "MessageFilter.Rule.Keep" : "MessageFilter.Rule.Hide")
                    rows.append(page.valueRow(id: "filter_result_" + rule.id, title: title, desc: desc, value: regramString(key)))
                }
            }
        }
        return (page, page.buildState())
    }
    return host.makeController(
        context: context,
        title: regramString("MessageFilter.Test.Title"),
        identifier: "regram.messageFilter.test",
        state: signal,
        onDisappear: cancel,
        onDeinit: cancel
    )
}

private func regramImportRules(context: any AccountContextProtocol) {
    let panel = NSOpenPanel()
    panel.allowedFileTypes = ["json", "txt"]
    panel.allowsMultipleSelection = false
    panel.beginSheetModal(for: context.window) { response in
        guard response == .OK, let url = panel.url else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let imported = try? RegramFilterImport.read(from: url)
            DispatchQueue.main.async {
                guard !context.isFrozen else { return }
                if let imported, let controller = RegramFilterImportController(context: context, data: imported.data) {
                    context.bindings.rootNavigation().push(controller)
                } else {
                    alert(for: context.window, info: regramString("MessageFilter.ImportFailed"))
                }
            }
        }
    }
}

private func regramExportRules(context: any AccountContextProtocol) {
    guard !RegramPreferences.shared.settings(accountId: context.peerId.toInt64()).filterRules.isEmpty else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = RGMessageFilter.exportFileName
    panel.beginSheetModal(for: context.window) { response in
        guard response == .OK, let url = panel.url else { return }
        do { try JSONEncoder().encode(RegramPreferences.shared.settings(accountId: context.peerId.toInt64()).filterRules).write(to: url, options: .atomic) }
        catch { alert(for: context.window, info: regramString("fileError")) }
    }
}
