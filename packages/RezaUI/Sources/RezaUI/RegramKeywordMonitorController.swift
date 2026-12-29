import AlertsUI
import Cocoa
import InputDataUI
import Localization
import LoomCore
import Postbox
import RezaCore
import RezaSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private func keywordMonitorHistoryChanges(accountId: Int64) -> Signal<Void, NoError> {
    Signal { subscriber in
        let token = NotificationCenter.default.addObserver(forName: RGKeywordMonitorHistory.didChange, object: nil, queue: nil) { notification in
            if notification.object as? Int64 == accountId {
                subscriber.putNext(())
            }
        }
        subscriber.putNext(())
        return ActionDisposable { NotificationCenter.default.removeObserver(token) }
    }
}

private struct KeywordMonitorDraft: Equatable {
    var name = ""
    var keyword = ""
    var matchMode: RGKeywordMonitorMatchMode = .contains
    var caseSensitive = false
    var editing = false
    var inputSync = 0
}

public func RegramKeywordMonitorController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let draft = Atomic(value: KeywordMonitorDraft())
    let draftPromise = ValuePromise(KeywordMonitorDraft(), ignoreRepeated: true)
    let selection = MetaDisposable()

    func currentConfig() -> RGKeywordMonitorConfig {
        RegramPreferences.shared.settings(accountId: accountId).keywordMonitorConfig
    }

    func updateDraft(_ transform: (inout KeywordMonitorDraft) -> Void) {
        draftPromise.set(draft.modify { current in
            var copy = current
            transform(&copy)
            return copy
        })
    }

    func updateSetting(_ key: String, _ value: RegramValue) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            settings[key] = value
        }
    }

    func toggleSetting(_ key: String) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            let current = settings.keywordMonitorConfig
            let next: Bool
            switch key {
            case RGKeywordMonitorSettings.enabledKey: next = !current.enabled
            case RGKeywordMonitorSettings.ignoreOwnKey: next = !current.ignoreOwnMessages
            case RGKeywordMonitorSettings.ignoreMutedKey: next = !current.ignoreMutedChats
            case RGKeywordMonitorSettings.ignoreActiveChatKey: next = !current.ignoreActiveChat
            case RGKeywordMonitorSettings.systemNotificationKey: next = !current.systemNotification
            case RGKeywordMonitorSettings.inAppBannerKey: next = !current.inAppBanner
            case RGKeywordMonitorSettings.soundKey: next = !current.sound
            default: next = !settings[key].bool
            }
            settings[key] = .bool(next)
        }
    }

    func editRule(_ id: String, transform: (inout RGKeywordMonitorRule) -> Void) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var rules = settings.keywordMonitorRules
            guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
            transform(&rules[index])
            settings.keywordMonitorRules = rules
        }
    }

    func removeRule(_ id: String) {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var rules = settings.keywordMonitorRules
            rules.removeAll { $0.id == id }
            settings.keywordMonitorRules = rules
        }
    }

    func clearAllRules() {
        let count = currentConfig().rules.count
        guard count > 0 else { return }
        let message = String(format: regramString("KeywordMonitor.Rules.ClearConfirm"), count)
        verifyAlert(
            for: context.window,
            header: regramString("KeywordMonitor.Rules.ClearAll"),
            information: message,
            ok: regramString("KeywordMonitor.Rules.ClearAll"),
            successHandler: { _ in
                RegramPreferences.shared.update(accountId: accountId) { $0.keywordMonitorRules = [] }
                showModalText(for: context.window, text: regramString("KeywordMonitor.Rules.Cleared"))
            }
        )
    }

    func addRule() {
        let value = draft.with { $0 }
        let candidate = RGKeywordMonitorRule(
            keyword: value.keyword,
            matchMode: value.matchMode,
            caseSensitive: value.caseSensitive,
            name: value.name
        )
        guard candidate.isValid else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var rules = settings.keywordMonitorRules
            guard !rules.contains(where: { $0.hasSameDefinition(as: candidate) }) else { return }
            rules.append(candidate)
            settings.keywordMonitorRules = rules
        }
        updateDraft {
            $0.name = ""
            $0.keyword = ""
            $0.inputSync += 1
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(
        draftPromise.get(),
        regramPreferenceChanges(accountId: accountId, keys: RGKeywordMonitorSettings.allKeys),
        keywordMonitorHistoryChanges(accountId: accountId),
        appearanceSignal
    ) |> map { value, settings, _, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let config = settings.keywordMonitorConfig
        let records = RGKeywordMonitorHistory.shared.records(accountId: accountId)
        let unreadCount = RGKeywordMonitorHistory.shared.unreadCount(accountId: accountId)

        let historyValue: String
        if unreadCount > 0 {
            historyValue = String(format: regramString("KeywordMonitor.History.Unread"), unreadCount)
        } else if !records.isEmpty {
            historyValue = "\(records.count)"
        } else {
            historyValue = ""
        }

        page.section(id: "master", footer: regramString("KeywordMonitor.Enable.Notice")) { rows in
            rows.append(page.toggleRow(
                id: "keywordMonitor.enabled",
                title: regramString("KeywordMonitor.Enable"),
                on: config.enabled,
                action: { toggleSetting(RGKeywordMonitorSettings.enabledKey) }
            ))
            rows.append(page.linkRow(
                id: "keywordMonitor.history",
                title: regramString("KeywordMonitor.History.Title"),
                value: historyValue,
                valueColor: unreadCount > 0 ? "accent" : "secondary",
                action: {
                    context.bindings.rootNavigation().push(RegramKeywordMonitorHistoryController(context: context))
                }
            ))
        }

        let candidate = RGKeywordMonitorRule(
            keyword: value.keyword,
            matchMode: value.matchMode,
            caseSensitive: value.caseSensitive,
            name: value.name
        )
        let isDuplicate = !candidate.keyword.isEmpty && config.rules.contains(where: { $0.hasSameDefinition(as: candidate) })
        let invalidRegex = value.matchMode == .regex && !candidate.keyword.isEmpty && !candidate.isValid
        let inputError = invalidRegex
            ? regramString("KeywordMonitor.Rule.InvalidRegex")
            : (isDuplicate ? regramString("KeywordMonitor.Rule.Duplicate") : "")
        let canAdd = candidate.isValid && !isDuplicate
        let addFooter = regramString("KeywordMonitor.Add.Notice")
            + (value.matchMode == .regex ? "\n" + regramString("KeywordMonitor.Add.RegexNotice") : "")

        let matchModeOptions = RGKeywordMonitorMatchMode.allCases.map { mode in
            (value: mode, title: regramString("KeywordMonitor.MatchMode." + mode.rawValue))
        }

        page.section(id: "addRule", header: regramString("KeywordMonitor.Add.Header"), footer: addFooter) { rows in
            rows.append(page.inputRow(
                id: "keywordMonitor.name",
                text: value.name,
                placeholder: regramString("KeywordMonitor.Rule.NamePlaceholder"),
                limit: RGKeywordMonitorRule.maximumNameLength,
                onChange: { text in updateDraft { $0.name = text } },
                onSubmit: addRule
            ))
            rows.append(page.inputRow(
                id: "keywordMonitor.input",
                text: value.keyword,
                placeholder: regramString(value.matchMode == .regex ? "KeywordMonitor.Add.PlaceholderRegex" : "KeywordMonitor.Add.Placeholder"),
                limit: RGKeywordMonitorRule.maximumKeywordLength,
                error: inputError,
                onChange: { text in updateDraft { $0.keyword = text } },
                onSubmit: addRule
            ))
            rows.append(page.selectorRow(
                id: "keywordMonitor.matchMode",
                title: regramString("KeywordMonitor.MatchMode"),
                current: value.matchMode,
                options: matchModeOptions,
                onSelect: { mode in updateDraft { $0.matchMode = mode } }
            ))
            rows.append(page.toggleRow(
                id: "keywordMonitor.caseSensitive",
                title: regramString("KeywordMonitor.CaseSensitive"),
                on: value.caseSensitive,
                action: { updateDraft { $0.caseSensitive.toggle() } }
            ))
            rows.append(page.actionRow(
                id: "keywordMonitor.add",
                title: regramString("KeywordMonitor.Add.Button"),
                enabled: canAdd,
                action: addRule
            ))
        }

        let rules = Array(config.rules.reversed())
        var headerMenu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [
            ("test", regramString("KeywordMonitor.Test.Title"), false, {
                context.bindings.rootNavigation().push(RegramKeywordMonitorTestController(context: context, rules: currentConfig().rules))
            })
        ]
        if !rules.isEmpty {
            headerMenu.append(("clearAll", regramString("KeywordMonitor.Rules.ClearAll"), true, clearAllRules))
        }

        page.section(
            id: "rules",
            header: regramString("KeywordMonitor.Rules.Header"),
            footer: rules.isEmpty ? "" : regramString("KeywordMonitor.Rules.Notice"),
            headerMenu: headerMenu
        ) { rows in
            if rules.isEmpty {
                rows.append(page.emptyRow(id: "keywordMonitor.rules.empty", title: regramString("KeywordMonitor.Rules.Empty")))
            } else {
                for rule in rules {
                    let previewPrefix = rule.keyword.prefix(120).prefix(while: { !$0.isNewline })
                    let keywordPreview = previewPrefix.endIndex == rule.keyword.endIndex ? rule.keyword : "\(previewPrefix)…"
                    var details: [String] = []
                    if rule.displayName != nil { details.append(keywordPreview) }
                    if !rule.isEnabled { details.append(regramString("KeywordMonitor.Rule.Disabled")) }
                    if rule.matchMode != .contains {
                        details.append(regramString("KeywordMonitor.MatchMode." + rule.matchMode.rawValue))
                    }
                    if rule.caseSensitive { details.append(regramString("KeywordMonitor.CaseSensitive")) }
                    if rule.peerIds.isEmpty {
                        details.append(regramString("KeywordMonitor.Rule.AllScopedChats"))
                    } else {
                        details.append(regramString("KeywordMonitor.Rule.SelectedChats") + " (\(rule.peerIds.count))")
                    }
                    if rule.matchMode == .regex && !rule.isValid {
                        details.append(regramString("KeywordMonitor.Rule.InvalidRegex"))
                    }

                    let menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [
                        ("toggle", regramString(rule.isEnabled ? "KeywordMonitor.Rule.Disable" : "KeywordMonitor.Rule.Enable"), false, {
                            editRule(rule.id) { $0.isEnabled.toggle() }
                        }),
                        ("chats", regramString("KeywordMonitor.Rule.SelectChats"), false, {
                            guard let current = currentConfig().rules.first(where: { $0.id == rule.id }) else { return }
                            selection.set((RegramUIHooks.shared.selectChats(context, current.peerIds.map(PeerId.init)) |> deliverOnMainQueue).start(next: { ids in
                                editRule(rule.id) { $0.peerIds = ids.map { $0.toInt64() } }
                            }))
                        }),
                        ("case", regramString("KeywordMonitor.CaseSensitive"), false, {
                            editRule(rule.id) { $0.caseSensitive.toggle() }
                        }),
                        ("delete", regramString("KeywordMonitor.Rule.Delete"), true, {
                            removeRule(rule.id)
                        })
                    ]

                    let title = rule.displayName ?? keywordPreview
                    let color = rule.isEnabled ? "text" : "secondary"
                    if value.editing {
                        rows.append(page.valueRow(
                            id: "keywordMonitor.rule." + rule.id,
                            title: title,
                            desc: details.joined(separator: " · "),
                            value: regramString("KeywordMonitor.Rule.Delete"),
                            color: color,
                            valueColor: "red",
                            menu: menu,
                            action: { removeRule(rule.id) }
                        ))
                    } else {
                        rows.append(page.linkRow(
                            id: "keywordMonitor.rule." + rule.id,
                            title: title,
                            desc: details.joined(separator: " · "),
                            color: color,
                            menu: menu,
                            action: {
                                if let current = currentConfig().rules.first(where: { $0.id == rule.id }) {
                                    context.bindings.rootNavigation().push(RegramKeywordMonitorRuleEditorController(context: context, rule: current))
                                }
                            }
                        ))
                    }
                }
            }
        }

        let scopeOptions = RGKeywordMonitorChatScope.allCases.map { scope in
            (value: scope, title: regramString("KeywordMonitor.ChatScope." + scope.rawValue))
        }
        let excludedCount = config.excludedPeerIds.count
        var excludedMenu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = []
        if excludedCount > 0 {
            excludedMenu.append(("clearExcluded", regramString("KeywordMonitor.ExcludedChats.Clear"), true, {
                updateSetting(RGKeywordMonitorSettings.excludedPeerIdsKey, .strings([]))
            }))
        }

        page.section(
            id: "scope",
            header: regramString("KeywordMonitor.Scope.Header"),
            footer: regramString("KeywordMonitor.IgnoreMuted.Notice")
        ) { rows in
            rows.append(page.selectorRow(
                id: "keywordMonitor.chatScope",
                title: regramString("KeywordMonitor.ChatScope"),
                current: config.chatScope,
                options: scopeOptions,
                onSelect: { scope in
                    updateSetting(RGKeywordMonitorSettings.chatScopeKey, .string(scope.rawValue))
                }
            ))
            rows.append(page.toggleRow(
                id: "keywordMonitor.ignoreOwn",
                title: regramString("KeywordMonitor.IgnoreOwn"),
                on: config.ignoreOwnMessages,
                action: { toggleSetting(RGKeywordMonitorSettings.ignoreOwnKey) }
            ))
            rows.append(page.toggleRow(
                id: "keywordMonitor.ignoreMuted",
                title: regramString("KeywordMonitor.IgnoreMuted"),
                on: config.ignoreMutedChats,
                action: { toggleSetting(RGKeywordMonitorSettings.ignoreMutedKey) }
            ))
            rows.append(page.toggleRow(
                id: "keywordMonitor.ignoreActiveChat",
                title: regramString("KeywordMonitor.IgnoreActiveChat"),
                on: config.ignoreActiveChat,
                action: { toggleSetting(RGKeywordMonitorSettings.ignoreActiveChatKey) }
            ))
            rows.append(page.linkRow(
                id: "keywordMonitor.excludedChats",
                title: regramString("KeywordMonitor.ExcludedChats"),
                value: excludedCount > 0 ? "\(excludedCount)" : "",
                menu: excludedMenu,
                action: {
                    let current = Array(currentConfig().excludedPeerIds).map(PeerId.init)
                    selection.set((RegramUIHooks.shared.selectChats(context, current) |> deliverOnMainQueue).start(next: { ids in
                        updateSetting(RGKeywordMonitorSettings.excludedPeerIdsKey, .strings(ids.map { String($0.toInt64()) }))
                    }))
                }
            ))
        }

        page.section(
            id: "alerts",
            header: regramString("KeywordMonitor.Alerts.Header"),
            footer: regramString("KeywordMonitor.Alerts.Notice")
        ) { rows in
            rows.append(page.toggleRow(
                id: "keywordMonitor.systemNotification",
                title: regramString("KeywordMonitor.SystemNotification"),
                on: config.systemNotification,
                action: { toggleSetting(RGKeywordMonitorSettings.systemNotificationKey) }
            ))
            rows.append(page.toggleRow(
                id: "keywordMonitor.inAppBanner",
                title: regramString("KeywordMonitor.InAppBanner"),
                on: config.inAppBanner,
                action: { toggleSetting(RGKeywordMonitorSettings.inAppBannerKey) }
            ))
            rows.append(page.toggleRow(
                id: "keywordMonitor.sound",
                title: regramString("KeywordMonitor.Sound"),
                on: config.sound,
                action: { toggleSetting(RGKeywordMonitorSettings.soundKey) }
            ))
        }

        let doneBar = RegramLoomDoneBar(
            title: value.editing ? L.navigation.done : L.navigation.edit,
            enabled: value.editing || !rules.isEmpty,
            loading: false,
            hidden: rules.isEmpty && !value.editing
        )
        return (page, page.buildState(doneBar: doneBar, focusItem: focusSetting, inputSync: value.inputSync))
    }

    return host.makeController(
        context: context,
        title: regramString("KeywordMonitor.Title"),
        identifier: "regram.keywordMonitor",
        state: signal,
        onDone: { updateDraft { $0.editing.toggle() } },
        onDeinit: { selection.dispose() }
    )
}

private struct KeywordRuleEditorState: Equatable {
    var name: String
    var keyword: String
    var matchMode: RGKeywordMonitorMatchMode
    var caseSensitive: Bool
    var isEnabled: Bool
    var peerIds: [Int64]
    var shakeRevision = 0
}

public func RegramKeywordMonitorRuleEditorController(context: any AccountContextProtocol, rule: RGKeywordMonitorRule) -> ViewController {
    let accountId = context.peerId.toInt64()
    let initial = KeywordRuleEditorState(
        name: rule.displayName ?? "",
        keyword: rule.keyword,
        matchMode: rule.matchMode,
        caseSensitive: rule.caseSensitive,
        isEnabled: rule.isEnabled,
        peerIds: rule.peerIds
    )
    let stateBox = Atomic(value: initial)
    let statePromise = ValuePromise(initial, ignoreRepeated: true)
    let selection = MetaDisposable()

    func update(_ transform: (inout KeywordRuleEditorState) -> Void) {
        statePromise.set(stateBox.modify { current in
            var copy = current
            transform(&copy)
            return copy
        })
    }

    func save() {
        let state = stateBox.with { $0 }
        let updated = RGKeywordMonitorRule(
            id: rule.id,
            keyword: state.keyword,
            matchMode: state.matchMode,
            caseSensitive: state.caseSensitive,
            isEnabled: state.isEnabled,
            peerIds: state.peerIds,
            excludedPeerIds: rule.excludedPeerIds,
            name: state.name
        )
        guard updated.isValid else {
            update { $0.shakeRevision += 1 }
            return
        }
        var duplicate = false
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var rules = settings.keywordMonitorRules
            if rules.contains(where: { $0.id != rule.id && $0.hasSameDefinition(as: updated) }) {
                duplicate = true
                return
            }
            guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
            rules[index] = updated
            settings.keywordMonitorRules = rules
        }
        if duplicate {
            update { $0.shakeRevision += 1 }
            return
        }
        context.bindings.rootNavigation().back()
    }

    func deleteRule() {
        RegramPreferences.shared.update(accountId: accountId) { settings in
            var rules = settings.keywordMonitorRules
            rules.removeAll { $0.id == rule.id }
            settings.keywordMonitorRules = rules
        }
        context.bindings.rootNavigation().back()
    }

    let peerTitlesSignal = statePromise.get()
        |> map { $0.peerIds }
        |> distinctUntilChanged
        |> mapToSignal { peerIds -> Signal<[Int64: String], NoError> in
            guard !peerIds.isEmpty else { return .single([:]) }
            return context.account.postbox.transaction { transaction in
                var names: [Int64: String] = [:]
                for rawId in peerIds {
                    if let remark = RGGroupRemarks.shared.name(accountId: accountId, peerId: rawId) {
                        names[rawId] = remark
                    } else if let peer = transaction.getPeer(PeerId(rawId)) {
                        names[rawId] = peer.displayTitle
                    } else {
                        names[rawId] = RegramPeerId.formattedDisplayId(for: rawId)
                    }
                }
                return names
            }
        }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(statePromise.get(), peerTitlesSignal, appearanceSignal) |> map { state, peerTitles, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let candidate = RGKeywordMonitorRule(
            id: rule.id,
            keyword: state.keyword,
            matchMode: state.matchMode,
            caseSensitive: state.caseSensitive,
            isEnabled: state.isEnabled,
            peerIds: state.peerIds,
            excludedPeerIds: rule.excludedPeerIds,
            name: state.name
        )
        let invalidRegex = state.matchMode == .regex && !candidate.keyword.isEmpty && !candidate.isValid
        let matchModeOptions = RGKeywordMonitorMatchMode.allCases.map { mode in
            (value: mode, title: regramString("KeywordMonitor.MatchMode." + mode.rawValue))
        }

        page.section(id: "ruleName", header: regramString("KeywordMonitor.Rule.NameHeader")) { rows in
            rows.append(page.inputRow(
                id: "kw_rule_name",
                text: state.name,
                placeholder: regramString("KeywordMonitor.Rule.NamePlaceholder"),
                limit: RGKeywordMonitorRule.maximumNameLength,
                onChange: { text in update { $0.name = text } },
                onSubmit: save
            ))
        }

        page.section(id: "rulePattern", header: regramString("KeywordMonitor.Rule.PatternHeader")) { rows in
            rows.append(page.inputRow(
                id: "kw_rule_pattern",
                text: state.keyword,
                placeholder: regramString(state.matchMode == .regex ? "KeywordMonitor.Add.PlaceholderRegex" : "KeywordMonitor.Add.Placeholder"),
                limit: RGKeywordMonitorRule.maximumKeywordLength,
                error: invalidRegex ? regramString("KeywordMonitor.Rule.InvalidRegex") : "",
                onChange: { text in update { $0.keyword = text } },
                onSubmit: save
            ))
            rows.append(page.selectorRow(
                id: "kw_rule_mode",
                title: regramString("KeywordMonitor.MatchMode"),
                current: state.matchMode,
                options: matchModeOptions,
                onSelect: { mode in update { $0.matchMode = mode } }
            ))
            rows.append(page.toggleRow(
                id: "kw_rule_case",
                title: regramString("KeywordMonitor.CaseSensitive"),
                on: state.caseSensitive,
                action: { update { $0.caseSensitive.toggle() } }
            ))
            rows.append(page.toggleRow(
                id: "kw_rule_enabled",
                title: regramString("KeywordMonitor.Rule.Enabled"),
                on: state.isEnabled,
                action: { update { $0.isEnabled.toggle() } }
            ))
        }

        let scopeSummary: String
        if state.peerIds.isEmpty {
            scopeSummary = regramString("KeywordMonitor.Rule.AllScopedChats")
        } else {
            let names = state.peerIds.prefix(2).compactMap { peerTitles[$0] }
            if state.peerIds.count <= 2 && !names.isEmpty {
                scopeSummary = names.joined(separator: ", ")
            } else {
                scopeSummary = "\(state.peerIds.count)"
            }
        }

        page.section(id: "ruleScope", header: regramString("KeywordMonitor.Rule.ScopeHeader")) { rows in
            rows.append(page.linkRow(
                id: "kw_rule_chats",
                title: regramString("KeywordMonitor.Rule.SelectChats"),
                value: scopeSummary,
                action: {
                    let existing = stateBox.with { $0.peerIds }.map(PeerId.init)
                    selection.set((RegramUIHooks.shared.selectChats(context, existing) |> deliverOnMainQueue).start(next: { ids in
                        update { $0.peerIds = ids.map { $0.toInt64() } }
                    }))
                }
            ))
            if !state.peerIds.isEmpty {
                rows.append(page.actionRow(
                    id: "kw_rule_reset_scope",
                    title: regramString("KeywordMonitor.Rule.ResetScope"),
                    action: { update { $0.peerIds = [] } }
                ))
            }
        }

        page.section(id: "ruleDelete") { rows in
            rows.append(page.actionRow(
                id: "kw_rule_delete",
                title: regramString("KeywordMonitor.Rule.Delete"),
                color: "red",
                action: deleteRule
            ))
        }

        let doneBar = RegramLoomDoneBar(title: L.navigation.done, enabled: candidate.isValid, loading: false, hidden: false)
        return (page, page.buildState(doneBar: doneBar, shakeId: "kw_rule_pattern", shakeRevision: state.shakeRevision))
    }

    return host.makeController(
        context: context,
        title: regramString("KeywordMonitor.Rule.EditTitle"),
        identifier: "regram.keywordMonitor.rule",
        state: signal,
        onDone: save,
        onDeinit: { selection.dispose() }
    )
}

private struct KeywordTestState: Equatable {
    var text = ""
    var results: [RGKeywordMonitorMatcher.MatchResult] = []
    var running = false
    var generation = UUID()
}

public func RegramKeywordMonitorTestController(context: any AccountContextProtocol, rules: [RGKeywordMonitorRule]) -> ViewController {
    let stateBox = Atomic(value: KeywordTestState())
    let promise = ValuePromise(KeywordTestState(), ignoreRepeated: true)

    func update(_ transform: (inout KeywordTestState) -> Void) {
        promise.set(stateBox.modify { current in
            var copy = current
            transform(&copy)
            return copy
        })
    }

    func cancel() {
        update {
            $0.generation = UUID()
            $0.running = false
        }
    }

    func runTest() {
        let current = stateBox.with { $0 }
        if current.running {
            cancel()
            return
        }
        guard !context.isFrozen, !current.text.isEmpty else { return }
        let sample = current.text
        let generation = UUID()
        update {
            $0.running = true
            $0.generation = generation
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var results: [RGKeywordMonitorMatcher.MatchResult] = []
            for rule in rules {
                guard stateBox.with({ $0.generation == generation }) else { return }
                results.append(RGKeywordMonitorMatcher.matchResult(rule: rule, text: sample))
            }
            DispatchQueue.main.async {
                guard stateBox.with({ $0.generation == generation }) else { return }
                update {
                    if $0.text == sample {
                        $0.results = results
                    }
                    $0.running = false
                }
            }
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "input") { rows in
            rows.append(page.inputRow(
                id: "kw_test_input",
                text: state.text,
                placeholder: regramString("KeywordMonitor.Test.Placeholder"),
                limit: 16000,
                onChange: { text in
                    update {
                        if $0.text != text {
                            $0.text = text
                            $0.results = []
                            $0.generation = UUID()
                            $0.running = false
                        }
                    }
                },
                onSubmit: runTest
            ))
            rows.append(page.actionRow(
                id: "kw_test_run",
                title: regramString(state.running ? "Common.Cancel" : "KeywordMonitor.Test.Run"),
                loading: state.running,
                enabled: state.running || !state.text.isEmpty,
                action: runTest
            ))
        }

        let evaluated = rules.enumerated().filter { state.results.indices.contains($0.offset) }
        if !evaluated.isEmpty {
            page.section(id: "results") { rows in
                for (index, rule) in evaluated {
                    let result = state.results[index]
                    let statusText: String
                    let valueColor: String
                    switch result {
                    case let .matched(matchedText, _):
                        statusText = String(format: regramString("KeywordMonitor.Test.Matched"), matchedText)
                        valueColor = "accent"
                    case .notMatched:
                        statusText = regramString("KeywordMonitor.Test.NotMatched")
                        valueColor = "secondary"
                    case .disabled:
                        statusText = regramString("KeywordMonitor.Rule.Disabled")
                        valueColor = "secondary"
                    case .invalidRegex:
                        statusText = regramString("KeywordMonitor.Rule.InvalidRegex")
                        valueColor = "red"
                    case .timedOut:
                        statusText = regramString("KeywordMonitor.Test.TimedOut")
                        valueColor = "red"
                    }
                    let title = rule.displayName ?? rule.keyword
                    let modeTitle = regramString("KeywordMonitor.MatchMode." + rule.matchMode.rawValue)
                    let desc = rule.displayName != nil ? "\(rule.keyword) · \(modeTitle)" : modeTitle
                    rows.append(page.valueRow(
                        id: "kw_test_result_" + rule.id,
                        title: title,
                        desc: desc,
                        value: statusText,
                        valueColor: valueColor
                    ))
                }
            }
        }

        return (page, page.buildState())
    }

    return host.makeController(
        context: context,
        title: regramString("KeywordMonitor.Test.Title"),
        identifier: "regram.keywordMonitor.test",
        state: signal,
        onDisappear: cancel,
        onDeinit: cancel
    )
}

private struct KeywordHistoryFilterState: Equatable {
    var keyword: String?
    var query = ""
    var searchClearRevision = 0
}

private struct ResolvedKeywordHistoryRow: Equatable {
    let record: RGKeywordMonitorRecord
    let chatTitle: String
    let dateText: String
}

public func RegramKeywordMonitorHistoryController(context: any AccountContextProtocol) -> ViewController {
    let accountId = context.peerId.toInt64()
    let filterBox = Atomic(value: KeywordHistoryFilterState())
    let filterPromise = ValuePromise(KeywordHistoryFilterState(), ignoreRepeated: true)

    func updateFilter(_ transform: (inout KeywordHistoryFilterState) -> Void) {
        filterPromise.set(filterBox.modify { current in
            var copy = current
            transform(&copy)
            return copy
        })
    }

    func openRecord(_ record: RGKeywordMonitorRecord) {
        guard !context.isFrozen else { return }
        RGKeywordMonitorHistory.shared.markRead(accountId: accountId, recordId: record.id)
        let id = MessageId(
            peerId: PeerId(record.messageId.peerId),
            namespace: record.messageId.namespace,
            id: record.messageId.id
        )
        RegramUIHooks.shared.openMessage(context, id, record.threadId)
    }

    func clearHistory() {
        let count = RGKeywordMonitorHistory.shared.records(accountId: accountId).count
        guard count > 0 else { return }
        let message = String(format: regramString("KeywordMonitor.History.ClearConfirm"), count)
        verifyAlert(
            for: context.window,
            header: regramString("KeywordMonitor.History.ClearAll"),
            information: message,
            ok: regramString("KeywordMonitor.History.ClearAll"),
            successHandler: { _ in
                RGKeywordMonitorHistory.shared.clear(accountId: accountId)
                showModalText(for: context.window, text: regramString("KeywordMonitor.History.Cleared"))
            }
        )
    }

    let resolvedSignal = combineLatest(
        keywordMonitorHistoryChanges(accountId: accountId),
        regramRemarkChanges(accountId: accountId),
        appearanceSignal
    ) |> mapToSignal { _, _, _ -> Signal<([ResolvedKeywordHistoryRow], [String], Int), NoError> in
        let records = RGKeywordMonitorHistory.shared.records(accountId: accountId)
        let keywords = RGKeywordMonitorHistory.shared.keywords(accountId: accountId)
        let unreadCount = RGKeywordMonitorHistory.shared.unreadCount(accountId: accountId)
        return context.account.postbox.transaction { transaction -> ([ResolvedKeywordHistoryRow], [String], Int) in
            let formatter = regramSearchDateFormatter()
            let rows = records.map { record -> ResolvedKeywordHistoryRow in
                let peerId = PeerId(record.messageId.peerId)
                let title = RGGroupRemarks.shared.name(accountId: accountId, peerId: record.messageId.peerId)
                    ?? transaction.getPeer(peerId)?.displayTitle
                    ?? record.chatTitle
                let date = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(record.messageTimestamp)))
                return ResolvedKeywordHistoryRow(record: record, chatTitle: title, dateText: date)
            }
            return (rows, keywords, unreadCount)
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(filterPromise.get(), resolvedSignal, appearanceSignal) |> map { filter, resolved, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let (allRows, keywords, unreadCount) = resolved
        let page = RegramLoomDeclarativePage()
        let language = appCurrentLanguage.primaryLanguage.languageCode
        let trimmedQuery = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)

        let keywordOptions: [(value: String?, title: String)] = [(nil, regramString("KeywordMonitor.History.AllKeywords"))]
            + keywords.map { (Optional($0), $0) }
        let effectiveKeyword = filter.keyword.flatMap { selected in
            keywords.contains(where: { $0.compare(selected, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }) ? selected : nil
        }

        if !keywords.isEmpty {
            page.section(id: "filter") { rows in
                rows.append(page.selectorRow(
                    id: "keywordMonitor.history.filter",
                    title: regramString("KeywordMonitor.History.Filter"),
                    current: effectiveKeyword,
                    options: keywordOptions,
                    onSelect: { selected in
                        updateFilter { $0.keyword = selected }
                    }
                ))
            }
        }

        let visibleRows = allRows.filter { row in
            if let keyword = effectiveKeyword {
                let hasKeyword = row.record.matchedKeywords.contains {
                    $0.compare(keyword, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
                }
                if !hasKeyword { return false }
            }
            if trimmedQuery.isEmpty { return true }
            let fields = [row.chatTitle, row.record.senderName, row.record.snippet] + row.record.matchedKeywords
            return fields.contains {
                $0.range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
            }
        }

        var headerMenu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = []
        if unreadCount > 0 {
            headerMenu.append(("markAllRead", regramString("KeywordMonitor.History.MarkAllRead"), false, {
                RGKeywordMonitorHistory.shared.markAllRead(accountId: accountId)
            }))
        }
        if !allRows.isEmpty {
            headerMenu.append(("clearAll", regramString("KeywordMonitor.History.ClearAll"), true, clearHistory))
        }

        let isFiltered = !trimmedQuery.isEmpty || effectiveKeyword != nil
        page.section(
            id: "records",
            header: regramString("KeywordMonitor.History.Title"),
            footer: allRows.isEmpty ? "" : regramString("KeywordMonitor.History.Notice"),
            headerMenu: headerMenu
        ) { rows in
            if visibleRows.isEmpty {
                rows.append(page.emptyRow(
                    id: "keywordMonitor.history.empty",
                    title: regramString(isFiltered ? "KeywordMonitor.History.NoResults" : "KeywordMonitor.History.Empty"),
                    buttonTitle: isFiltered ? regramString("KeywordMonitor.History.AllKeywords") : "",
                    action: isFiltered ? {
                        updateFilter {
                            $0.keyword = nil
                            $0.query = ""
                            $0.searchClearRevision += 1
                        }
                    } : nil
                ))
            } else {
                for row in visibleRows {
                    let record = row.record
                    let unreadPrefix = record.isRead ? "" : "● "
                    let title: String
                    if !record.senderName.isEmpty && record.senderName != row.chatTitle {
                        title = "\(unreadPrefix)\(row.chatTitle) · \(record.senderName)"
                    } else {
                        title = "\(unreadPrefix)\(row.chatTitle)"
                    }

                    let highlightTokens = [record.matchedText, trimmedQuery]
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .joined(separator: " ")
                    let spans = highlightTokens.isEmpty
                        ? Value.null
                        : regramLoomHighlightSpans(record.snippet, query: highlightTokens, language: language, baseColor: "secondary")
                    let footer = record.matchedKeywords.map { "#" + $0 }.joined(separator: "  ")
                    let peerId = PeerId(record.messageId.peerId)

                    let menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = [
                        ("goto", L.message.contextGoto, false, { openRecord(record) }),
                        ("openChat", regramString("KeywordMonitor.History.OpenChat"), false, {
                            RegramUIHooks.shared.openPeerInfo(context, peerId)
                        }),
                        ("copy", regramString("KeywordMonitor.History.CopyText"), false, {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(record.snippet, forType: .string)
                        }),
                        ("delete", regramString("KeywordMonitor.History.Delete"), true, {
                            RGKeywordMonitorHistory.shared.remove(accountId: accountId, recordId: record.id)
                        })
                    ]

                    rows.append(page.messageRow(
                        id: "kw_record_" + record.id,
                        title: title,
                        date: row.dateText,
                        desc: record.snippet,
                        spans: spans,
                        footer: footer,
                        menu: menu,
                        action: { openRecord(record) }
                    ))
                }
            }
        }

        if !allRows.isEmpty {
            page.section(id: "actions") { rows in
                if unreadCount > 0 {
                    rows.append(page.actionRow(
                        id: "keywordMonitor.history.markAllRead",
                        title: regramString("KeywordMonitor.History.MarkAllRead"),
                        action: { RGKeywordMonitorHistory.shared.markAllRead(accountId: accountId) }
                    ))
                }
                rows.append(page.actionRow(
                    id: "keywordMonitor.history.clearAll",
                    title: regramString("KeywordMonitor.History.ClearAll"),
                    color: "red",
                    action: clearHistory
                ))
            }
        }

        return (page, page.buildState(
            showSearch: !allRows.isEmpty || !trimmedQuery.isEmpty,
            searchPlaceholder: regramString("Settings.Search.Placeholder"),
            searchClearRevision: filter.searchClearRevision
        ))
    }

    return host.makeController(
        context: context,
        title: regramString("KeywordMonitor.History.Title"),
        identifier: "regram.keywordMonitor.history",
        state: signal,
        onSearch: { query in updateFilter { $0.query = query } }
    )
}
