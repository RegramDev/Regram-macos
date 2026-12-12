import AlertsUI
import Cocoa
import InputDataUI
import LoomCore
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private func regramPrivacyToolsController(context: any AccountContextProtocol, ghostMode: Bool, focusSetting: String?) -> ViewController {
    let groups: [[(String, String)]] = ghostMode ? [[
        ("ghostDontReadStories", "Ghost.DontReadStories"),
        ("ghostDontSendOnline", "Ghost.DontSendOnline"),
        ("ghostDontSendTyping", "Ghost.DontSendTyping")
    ]] : [[
        ("antiRevoke", "AntiFeatures.Revoke"),
        ("antiRevokeSkipBots", "AntiFeatures.SkipBots")
    ], [
        ("saveEditHistory", "AntiFeatures.EditHistory"),
        ("antiAutoDelete", "AntiFeatures.AutoDelete"),
        ("antiSelfDestruct", "AntiFeatures.SelfDestruct"),
        ("allowSavingProtectedContent", "AntiFeatures.SaveProtected"),
        ("allowDownloadingStories", "AntiFeatures.SaveProtectedStories"),
        ("disableAllAds", "AntiFeatures.DisableAds")
    ]]
    let pagePrefix = ghostMode ? "ghostMode" : "antiFeatures"
    let accountId = context.peerId.toInt64()
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let antiRevokeActive = settings["antiRevoke"].bool || !settings["antiRevokePeerIds"].strings.isEmpty
        for (groupIndex, keys) in groups.enumerated() {
            let isLastGroup = groupIndex + 1 == groups.count
            let showsMarker = !ghostMode && groupIndex == 0
            page.section(id: "privacy_\(groupIndex)", footer: isLastGroup ? regramString(ghostMode ? "Ghost.Notice" : "AntiFeatures.Notice") : "") { rows in
                for item in keys {
                    let enabled = item.0 != "antiRevokeSkipBots" || antiRevokeActive
                    let desc = item.0 == "allowSavingProtectedContent" ? regramString("protectedExport.notice") : ""
                    rows.append(page.toggleRow(id: pagePrefix + "." + item.0, title: regramString(item.1), desc: desc, on: settings[item.0].bool, enabled: enabled, action: {
                        RegramPreferences.shared.update(accountId: accountId) {
                            guard item.0 != "antiRevokeSkipBots" || $0["antiRevoke"].bool || !$0["antiRevokePeerIds"].strings.isEmpty else { return }
                            $0[item.0] = .bool(!$0[item.0].bool)
                        }
                    }))
                }
                if showsMarker {
                    let markerStyle = RegramRevokedMarker(settings: settings).style
                    rows.append(page.linkRow(id: "antiFeatures.revokedMarker", title: regramString("RevokedMarker.Title"), value: regramString("RevokedMarker.Style." + markerStyle.rawValue), enabled: antiRevokeActive, action: {
                        let current = RegramPreferences.shared.settings(accountId: accountId)
                        guard current["antiRevoke"].bool || !current["antiRevokePeerIds"].strings.isEmpty else { return }
                        context.bindings.rootNavigation().push(RegramRevokedMarkerController(context: context))
                    }))
                }
            }
        }
        return (page, page.buildState(focusItem: focusSetting))
    }
    return host.makeController(
        context: context,
        title: regramString(ghostMode ? "Ghost.Header" : "AntiFeatures.Header"),
        identifier: ghostMode ? "regram.ghostMode" : "regram.antiFeatures",
        state: signal
    )
}

public func RegramAntiFeaturesController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    regramPrivacyToolsController(context: context, ghostMode: false, focusSetting: focusSetting)
}

public func RegramGhostModeController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    regramPrivacyToolsController(context: context, ghostMode: true, focusSetting: focusSetting)
}

private struct RevokedMarkerEditorState: Equatable {
    var marker: RegramRevokedMarker
    var inputSync: Int = 0
}

public func RegramRevokedMarkerController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let initial = RevokedMarkerEditorState(marker: RegramRevokedMarker(settings: RegramPreferences.shared.settings(accountId: accountId)))
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    func update(_ transform: (inout RevokedMarkerEditorState) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; transform(&copy); return copy })
    }
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: accountId), appearanceSignal) |> map { editor, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let marker = editor.marker
        let antiRevokeActive = settings["antiRevoke"].bool || !settings["antiRevokePeerIds"].strings.isEmpty
        guard antiRevokeActive else {
            page.section(id: "disabled", footer: regramString("RevokedMarker.RequiresEnabled")) { _ in }
            return (page, page.buildState(focusItem: focusSetting, inputSync: editor.inputSync))
        }
        let invalidColor = marker.style != .none && !marker.color.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && RegramRevokedMarker.rgb(marker.color) == nil
        let styleOptions = RegramRevokedMarker.Style.allCases.map { style in
            (value: style, title: regramString("RevokedMarker.Style." + style.rawValue))
        }
        page.section(id: "style", footer: regramString("RevokedMarker.Notice")) { rows in
            rows.append(page.selectorRow(id: "revokedMarker.style", title: regramString("RevokedMarker.Style"), current: marker.style, options: styleOptions, onSelect: { style in
                update {
                    $0.marker.style = style
                    $0.inputSync += 1
                }
            }))
            if marker.style == .text {
                rows.append(page.inputRow(id: "revokedMarker.text", text: marker.text, label: regramString("RevokedMarker.Text"), placeholder: regramString("RevokedMarker.DefaultText"), limit: 384, onChange: { value in
                    let cleaned = value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
                    update { $0.marker.text = cleaned }
                }))
            }
            if marker.style != .none {
                rows.append(page.inputRow(id: "revokedMarker.color", text: marker.color, label: regramString("RevokedMarker.Color"), placeholder: "#RRGGBB", limit: 32, error: invalidColor ? regramString("RevokedMarker.InvalidColor") : "", onChange: { value in
                    update { $0.marker.color = value.uppercased() }
                }))
            }
        }
        page.section(id: "dim") { rows in
            rows.append(page.toggleRow(id: "revokedMarker.dimMessages", title: regramString("RevokedMarker.DimMessages"), on: settings["revokedMarkerDimMessages"].bool, action: {
                let current = RegramPreferences.shared.settings(accountId: accountId)
                guard current["antiRevoke"].bool || !current["antiRevokePeerIds"].strings.isEmpty else { return }
                RegramPreferences.shared.update(accountId: accountId) { $0["revokedMarkerDimMessages"] = .bool(!$0["revokedMarkerDimMessages"].bool) }
                update { $0.marker.dimMessages = RegramPreferences.shared.settings(accountId: accountId)["revokedMarkerDimMessages"].bool }
            }))
        }
        page.section(id: "preview", header: regramString("RevokedMarker.Preview")) { rows in
            var spans: [Value] = []
            if let label = marker.label(defaultText: regramString("RevokedMarker.DefaultText")) {
                let colorToken: String
                if let rgb = RegramRevokedMarker.rgb(marker.color) {
                    colorToken = String(format: "#%02x%02x%02xff", (rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255)
                } else {
                    colorToken = "secondary"
                }
                spans.append(.record(["text": .string(label + " "), "color": .string(colorToken)]))
            }
            spans.append(.record(["text": .string("12:34"), "color": .string("secondary")]))
            rows.append(page.textBlockRow(id: "revokedMarker.preview", title: "12:34", spans: .list(spans)))
        }
        page.section(id: "save") { rows in
            rows.append(page.actionRow(id: "revokedMarker.apply", title: regramString("Common.Save"), enabled: !invalidColor, action: {
                var next = stateBox.with { $0.marker }
                next.text = RegramRevokedMarker.normalizedText(next.text)
                let current = RegramPreferences.shared.settings(accountId: accountId)
                next.dimMessages = current["revokedMarkerDimMessages"].bool
                guard !context.isFrozen,
                      current["antiRevoke"].bool || !current["antiRevokePeerIds"].strings.isEmpty,
                      next.style == .none || next.color.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || RegramRevokedMarker.rgb(next.color) != nil else { return }
                RegramPreferences.shared.update(accountId: accountId) { next.apply(to: &$0) }
                showModalText(for: context.window, text: regramString("RevokedMarker.Saved"))
            }))
        }
        return (page, page.buildState(focusItem: focusSetting, inputSync: editor.inputSync))
    }
    return host.makeController(context: context, title: regramString("RevokedMarker.Title"), identifier: "regram.revokedMarker", state: signal)
}
