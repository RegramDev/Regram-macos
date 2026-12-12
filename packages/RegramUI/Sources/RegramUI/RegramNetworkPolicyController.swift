import AlertsUI
import Cocoa
import InputDataUI
import RegramCore
import RegramServices
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private struct RegramNetworkEditorState: Equatable {
    var policy: RegramNetworkPolicy
    var failure: String?
    var inputSync: Int = 0
}

public func RegramNetworkPolicyController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let policy = RegramNetworkPolicy(settings: RegramPreferences.shared.settings(accountId: accountId))
    let initial = RegramNetworkEditorState(policy: policy, failure: RegramDNSDiagnostics.lastFailure(endpoint: policy.endpoint))
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let actions = DisposableSet()
    func update(_ transform: (inout RegramNetworkEditorState) -> Void) {
        promise.set(stateBox.modify { state in var copy = state; transform(&copy); return copy })
    }
    actions.add((regramPreferenceChanges(accountId: accountId)
        |> map { _ in RegramNetworkPolicy(settings: RegramPreferences.shared.settings(accountId: accountId)) }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { policy in
            update {
                if $0.policy.endpoint != policy.endpoint || $0.policy.dnsMode != policy.dnsMode {
                    $0.inputSync += 1
                }
                $0.policy = policy
                $0.failure = RegramDNSDiagnostics.lastFailure(endpoint: policy.endpoint)
            }
        }))
    let observer = NotificationCenter.default.addObserver(forName: RegramDNSDiagnostics.failureDidChange, object: nil, queue: .main) { _ in
        update { $0.failure = RegramDNSDiagnostics.lastFailure(endpoint: $0.policy.endpoint) }
    }
    actions.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let policy = state.policy
        let page = RegramLoomDeclarativePage()
        let dnsOptions = RegramNetworkPolicy.DNSMode.allCases.map { (value: $0, title: regramString($0.titleKey)) }
        var endpointErrors: [String] = []
        if policy.dnsMode == .custom {
            if !RegramNetworkPolicy.validEndpoint(policy.endpoint) {
                endpointErrors.append(regramString("NetworkPolicy.InvalidURL"))
            }
            if let failure = state.failure {
                endpointErrors.append(regramString("NetworkPolicy.DoHFailure." + failure))
            }
        }
        page.section(id: "dns", header: regramString("NetworkPolicy.DNSMode"), footer: regramString("NetworkPolicy.DoHNotice")) { rows in
            rows.append(page.selectorRow(id: "networkPolicy.enabled", title: regramString("NetworkPolicy.DNSMode"), current: policy.dnsMode, options: dnsOptions, onSelect: { mode in
                update {
                    $0.policy.dnsMode = mode
                    $0.inputSync += 1
                }
            }))
            if policy.dnsMode == .custom {
                rows.append(page.inputRow(
                    id: "networkPolicy.endpoint",
                    text: policy.endpoint,
                    label: regramString("NetworkPolicy.Endpoint"),
                    placeholder: "https://dns.google/resolve",
                    error: endpointErrors.joined(separator: "\n"),
                    onChange: { endpoint in
                        update {
                            $0.policy.endpoint = endpoint
                            $0.failure = RegramDNSDiagnostics.lastFailure(endpoint: endpoint)
                        }
                    }
                ))
            }
        }
        let ipOptions = RegramNetworkPolicy.IPVersion.sourceOrder.map { (value: $0, title: regramString($0.titleKey)) }
        page.section(id: "ip", footer: regramString("NetworkPolicy.IPNotice")) { rows in
            rows.append(page.selectorRow(id: "networkPolicy.ipVersion", title: regramString("NetworkPolicy.IP"), current: policy.ipVersion, options: ipOptions, onSelect: { version in
                update { $0.policy.ipVersion = version }
            }))
        }
        page.section(id: "backup", footer: regramString("NetworkPolicy.BackupNotice")) { rows in
            rows.append(page.toggleRow(id: "networkPolicy.disableBackup", title: regramString("NetworkPolicy.DisableBackup"), on: policy.disableBackupAddresses, action: {
                update { $0.policy.disableBackupAddresses.toggle() }
            }))
        }
        page.section(id: "test") { rows in
            rows.append(page.linkRow(id: "networkPolicy.test", title: regramString("DNSDiagnostics.Title"), action: {
                context.bindings.rootNavigation().push(RegramDNSController(context: context, policy: stateBox.with { $0.policy }))
            }))
        }
        let canApply = policy.dnsMode != .custom || RegramNetworkPolicy.validEndpoint(policy.endpoint)
        page.section(id: "apply") { rows in
            rows.append(page.actionRow(id: "networkPolicy.apply", title: regramString("NetworkPolicy.Apply"), enabled: canApply, action: {
                let current = stateBox.with { $0.policy }
                guard current.dnsMode != .custom || RegramNetworkPolicy.validEndpoint(current.endpoint) else { return }
                RegramPreferences.shared.update(accountId: accountId) { current.apply(to: &$0) }
                showModalText(for: context.window, text: regramString("NetworkPolicy.Applied"))
            }))
        }
        return (page, page.buildState(focusItem: focusSetting, inputSync: state.inputSync))
    }
    return host.makeController(
        context: context,
        title: regramString("NetworkPolicy.Title"),
        identifier: "regram.networkPolicy",
        state: signal,
        onDeinit: { actions.dispose() }
    )
}
