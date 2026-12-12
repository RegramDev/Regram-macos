import Cocoa
import InputDataUI
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private struct LinkPreviewDraft: Equatable {
    var xHost: String
    var instagramHost: String
    var inputSync = 0
}

public func RegramLinkPreviewSettingsController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let currentSettings = RegramPreferences.shared.settings(accountId: accountId)
    let initial = LinkPreviewDraft(xHost: currentSettings["linkPreviewXHost"].string, instagramHost: currentSettings["linkPreviewInstagramHost"].string)
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    func update(_ transform: (inout LinkPreviewDraft) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; transform(&copy); return copy })
    }
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(regramPreferenceChanges(accountId: accountId), promise.get(), appearanceSignal) |> map { settings, draft, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "enabled", footer: regramString("ios.LinkPreview.Repair.Notice")) { rows in
            rows.append(page.toggleRow(id: "linkPreview.enabled", title: regramString("ios.LinkPreview.Repair"), on: settings["fixLinkPreviews"].bool, action: {
                RegramPreferences.shared.update(accountId: accountId) { $0["fixLinkPreviews"] = .bool(!$0["fixLinkPreviews"].bool) }
            }))
        }
        let xInvalid = !draft.xHost.isEmpty && !RGLinkPreviewRules.isValidHost(draft.xHost)
        let igInvalid = !draft.instagramHost.isEmpty && !RGLinkPreviewRules.isValidHost(draft.instagramHost)
        page.section(id: "services", header: regramString("ios.LinkPreview.Services"), footer: regramString("ios.LinkPreview.InvalidHost")) { rows in
            rows.append(page.inputRow(
                id: "linkPreview.xHost",
                text: draft.xHost,
                label: regramString("ios.LinkPreview.XService"),
                placeholder: RGLinkPreviewRules.defaultXHost,
                limit: 253,
                error: xInvalid ? regramString("ios.LinkPreview.InvalidHost") : "",
                onChange: { value in
                    update { $0.xHost = value }
                    if RGLinkPreviewRules.isValidHost(value) {
                        RegramPreferences.shared.update(accountId: accountId) {
                            $0["linkPreviewXHost"] = .string(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                        }
                    }
                }
            ))
            rows.append(page.inputRow(
                id: "linkPreview.instagramHost",
                text: draft.instagramHost,
                label: regramString("ios.LinkPreview.InstagramService"),
                placeholder: RGLinkPreviewRules.defaultInstagramHost,
                limit: 253,
                error: igInvalid ? regramString("ios.LinkPreview.InvalidHost") : "",
                onChange: { value in
                    update { $0.instagramHost = value }
                    if RGLinkPreviewRules.isValidHost(value) {
                        RegramPreferences.shared.update(accountId: accountId) {
                            $0["linkPreviewInstagramHost"] = .string(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                        }
                    }
                }
            ))
            rows.append(page.actionRow(id: "linkPreview.reset", title: regramString("ios.Common.Reset"), action: {
                RegramPreferences.shared.update(accountId: accountId) { next in
                    next["linkPreviewXHost"] = .string(RGLinkPreviewRules.defaultXHost)
                    next["linkPreviewInstagramHost"] = .string(RGLinkPreviewRules.defaultInstagramHost)
                }
                update {
                    $0.xHost = RGLinkPreviewRules.defaultXHost
                    $0.instagramHost = RGLinkPreviewRules.defaultInstagramHost
                    $0.inputSync += 1
                }
            }))
        }
        return (page, page.buildState(focusItem: focusSetting, inputSync: draft.inputSync))
    }
    return host.makeController(
        context: context,
        title: regramString("ios.LinkPreview.Repair"),
        identifier: "regram.linkPreview",
        state: signal
    )
}
